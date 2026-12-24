//! Our temporal upscaler (taau.wgsl): one pass per frame at the output size over the same inputs as FSR 3.1, far
//! cheaper on large outputs (a VR eye). Jittered samples filtered into the output pixel, the history along the
//! motion vectors, clipped to the samples' colour range; then RCAS sharpening (taau_sharpen.wgsl) as Upscaling
//! Sharpness says.

use super::{Inputs, Upscaler};
use crate::render::{Gpu, Put};

/// The most frames the history counts: its share never drops below 1 / this.
const MAX_FRAMES: f32 = 24.0;

pub struct Taau {
    pipeline: wgpu::ComputePipeline,
    uniform: wgpu::Buffer,
    sharpen: wgpu::ComputePipeline,
    sharpen_uniform: wgpu::Buffer,
    /// The sharpened output (the history stays unsharpened).
    sharpened: Option<wgpu::Texture>,
    sampler: wgpu::Sampler,
    /// Last frame's result and this frame's target, swapped each frame.
    history: Option<[wgpu::Texture; 2]>,
    current: usize,
}

impl Taau {
    pub fn new(gpu: &Gpu) -> Self {
        let device = &gpu.device;
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("taau"),
            source: wgpu::ShaderSource::Wgsl(include_str!("taau.wgsl").into()),
        });
        let pipe = |label, module: &wgpu::ShaderModule| {
            device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label: Some(label),
                layout: None,
                module,
                entry_point: Some("main"),
                compilation_options: Default::default(),
                cache: None,
            })
        };
        let buf = |label, size| {
            device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(label),
                size,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        };
        let pipeline = pipe("taau", &module);
        let uniform = buf("taau", 32);
        let sharpen = pipe(
            "taau sharpen",
            &device.create_shader_module(wgpu::ShaderModuleDescriptor {
                label: Some("taau sharpen"),
                source: wgpu::ShaderSource::Wgsl(include_str!("taau_sharpen.wgsl").into()),
            }),
        );
        let sharpen_uniform = buf("taau sharpen", 16);
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("taau history"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        Taau { pipeline, uniform, sharpen, sharpen_uniform, sharpened: None, sampler, history: None, current: 0 }
    }
}

impl Upscaler for Taau {
    fn name(&self) -> &'static str {
        "temporal (ours)"
    }

    fn dispatch(&mut self, gpu: &Gpu, encoder: &mut wgpu::CommandEncoder, inp: &Inputs) -> Option<wgpu::TextureView> {
        let out = inp.output;
        let mut reset = inp.reset;
        if self.history.as_ref().is_none_or(|h| [h[0].width(), h[0].height()] != out) {
            use wgpu::TextureUsages as U;
            let t = |label| {
                super::tex(gpu, label, out, super::COLOR_FORMAT, U::STORAGE_BINDING | U::TEXTURE_BINDING | U::COPY_SRC)
            };
            self.history = Some([t("taau history 1"), t("taau history 2")]);
            reset = true;
        }
        let h = self.history.as_ref()?;
        let (prev, next) = (&h[self.current], &h[1 - self.current]);
        self.current = 1 - self.current;
        let u = [
            inp.render[0] as f32,
            inp.render[1] as f32,
            out[0] as f32,
            out[1] as f32,
            inp.jitter[0],
            inp.jitter[1],
            reset as u32 as f32,
            MAX_FRAMES,
        ];
        gpu.queue.put(&self.uniform, 0, bytemuck::cast_slice(&u));
        let view = |t: &wgpu::Texture| t.create_view(&Default::default());
        let depth = inp
            .depth
            .create_view(&wgpu::TextureViewDescriptor { aspect: wgpu::TextureAspect::DepthOnly, ..Default::default() });
        let next_view = view(next);
        let entries = [
            wgpu::BindGroupEntry { binding: 0, resource: self.uniform.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&view(inp.color)) },
            wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&depth) },
            wgpu::BindGroupEntry { binding: 3, resource: wgpu::BindingResource::TextureView(&view(inp.motion)) },
            wgpu::BindGroupEntry { binding: 4, resource: wgpu::BindingResource::TextureView(&view(inp.reactive)) },
            wgpu::BindGroupEntry { binding: 5, resource: wgpu::BindingResource::TextureView(&view(prev)) },
            wgpu::BindGroupEntry { binding: 6, resource: wgpu::BindingResource::Sampler(&self.sampler) },
            wgpu::BindGroupEntry { binding: 7, resource: wgpu::BindingResource::TextureView(&next_view) },
        ];
        let group = gpu.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("taau"),
            layout: &self.pipeline.get_bind_group_layout(0),
            entries: &entries,
        });
        let mut pass =
            encoder.begin_compute_pass(&wgpu::ComputePassDescriptor { label: Some("taau"), timestamp_writes: None });
        pass.set_pipeline(&self.pipeline);
        pass.set_bind_group(0, &group, &[]);
        pass.dispatch_workgroups(out[0].div_ceil(8), out[1].div_ceil(8), 1);
        drop(pass);
        if inp.sharpness <= 0.0 {
            self.sharpened = None;
            return Some(next_view);
        }
        if self.sharpened.as_ref().is_none_or(|t| [t.width(), t.height()] != out) {
            use wgpu::TextureUsages as U;
            let usage = U::STORAGE_BINDING | U::TEXTURE_BINDING | U::COPY_SRC;
            self.sharpened = Some(super::tex(gpu, "taau sharpened", out, super::COLOR_FORMAT, usage));
        }
        let sharp = view(self.sharpened.as_ref()?);
        // FSR's mapping: sharpness 1 is RCAS at full strength, 0 two stops down.
        let k = (-(2.0 - 2.0 * inp.sharpness.min(1.0))).exp2();
        gpu.queue.put(&self.sharpen_uniform, 0, bytemuck::cast_slice(&[out[0] as f32, out[1] as f32, k, 0.0]));
        let group = gpu.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("taau sharpen"),
            layout: &self.sharpen.get_bind_group_layout(0),
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: self.sharpen_uniform.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&next_view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&sharp) },
            ],
        });
        let mut pass = encoder
            .begin_compute_pass(&wgpu::ComputePassDescriptor { label: Some("taau sharpen"), timestamp_writes: None });
        pass.set_pipeline(&self.sharpen);
        pass.set_bind_group(0, &group, &[]);
        pass.dispatch_workgroups(out[0].div_ceil(8), out[1].div_ceil(8), 1);
        drop(pass);
        Some(sharp)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A frame of a vertical edge at render x `edge` (unjittered), drawn with `jitter`, upscaled 2x from nothing:
    /// where the output crosses half way.
    fn crossing(gpu: &Gpu, taau: &mut Taau, edge: f32, jitter: [f32; 2]) -> f32 {
        use wgpu::TextureUsages as U;
        let (render, output) = ([64u32, 32], [128u32, 64]);
        let color =
            super::super::tex(gpu, "colour", render, wgpu::TextureFormat::Rgba8Unorm, U::TEXTURE_BINDING | U::COPY_DST);
        // Render pixel i saw the point at i + 0.5 - jitter.
        let row: Vec<u8> = (0..render[0])
            .flat_map(|i| {
                let v = if i as f32 + 0.5 - jitter[0] > edge { 255 } else { 0 };
                [v, v, v, 255]
            })
            .collect();
        let data: Vec<u8> = (0..render[1]).flat_map(|_| row.clone()).collect();
        gpu.queue.write_texture(
            color.as_image_copy(),
            &data,
            wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(render[0] * 4), rows_per_image: None },
            color.size(),
        );
        let depth = super::super::tex(gpu, "depth", render, crate::render::DEPTH_FORMAT, U::TEXTURE_BINDING);
        let motion = super::super::tex(gpu, "motion", render, super::super::MOTION_FORMAT, U::TEXTURE_BINDING);
        let mask = super::super::tex(gpu, "mask", render, super::super::MASK_FORMAT, U::TEXTURE_BINDING);
        let inputs = Inputs {
            color: &color,
            depth: &depth,
            motion: &motion,
            reactive: &mask,
            composition: &mask,
            render,
            output,
            jitter,
            reset: true,
            dt_ms: 16.0,
            near: 0.1,
            far: 100.0,
            fov_y: 1.0,
            reversed_z: false,
            meters_per_unit: 1.0,
            exposure: 1.0,
            sharpness: 0.0,
        };
        let mut enc = gpu.device.create_command_encoder(&Default::default());
        let view = taau.dispatch(gpu, &mut enc, &inputs).expect("output");
        let tex = view.texture();
        let row = (output[0] * 8).next_multiple_of(256);
        let buf = gpu.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: (row * output[1]) as u64,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        enc.copy_texture_to_buffer(
            tex.as_image_copy(),
            wgpu::TexelCopyBufferInfo {
                buffer: &buf,
                layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(row), rows_per_image: None },
            },
            tex.size(),
        );
        gpu.queue.submit([enc.finish()]);
        buf.slice(..).map_async(wgpu::MapMode::Read, |_| {});
        let _ = gpu.device.poll(wgpu::PollType::wait_indefinitely());
        let d = buf.slice(..).get_mapped_range().unwrap();
        let y = (output[1] / 2) as usize * row as usize;
        let red = |x: usize| super::super::capture::f16_to_f32(u16::from_le_bytes([d[y + x * 8], d[y + x * 8 + 1]]));
        let x = (1..output[0] as usize).find(|&x| red(x) >= 0.5).expect("an edge");
        let (a, b) = (red(x - 1), red(x));
        // The output pixel's centre, in render pixels.
        ((x - 1) as f32 + (0.5 - a) / (b - a) + 0.5) / 2.0
    }

    /// The jittered samples are put back where they were taken: the edge stays put whatever the jitter.
    #[test]
    fn jitter_put_back() {
        let Ok(gpu) = crate::render::Gpu::headless() else { return };
        if super::super::supported(&gpu).is_err() {
            return;
        }
        let mut taau = Taau::new(&gpu);
        let edge = 20.3;
        for j in [[-0.45, 0.0], [0.0, 0.0], [0.3, 0.2], [0.45, -0.3]] {
            let c = crossing(&gpu, &mut taau, edge, j);
            // Half way between the last dark sample and the first bright one, where they were taken.
            let want = (edge + j[0] - 0.5).floor() + 1.0 - j[0];
            assert!((c - want).abs() < 0.25, "jitter {j:?}: edge at {c}, want {want}");
        }
    }
}
