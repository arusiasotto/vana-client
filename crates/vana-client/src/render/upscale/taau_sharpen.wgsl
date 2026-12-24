// RCAS (robust contrast-adaptive sharpening, as AMD FSR's; MIT) over our temporal upscaler's result
// (render/upscale/taau.rs): each pixel pushed away from its four neighbours as far as they allow without clipping.
struct U {
    // Output size, then the sharpening (0 none .. 1 most, as RCAS's exp2(-stops)).
    v: vec4<f32>,
};
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var src: texture_2d<f32>;
@group(0) @binding(2) var dst: texture_storage_2d<rgba16float, write>;

fn at(p: vec2<i32>) -> vec3<f32> {
    let last = vec2<i32>(u.v.xy) - 1;
    return clamp(textureLoad(src, clamp(p, vec2<i32>(0), last), 0).rgb, vec3<f32>(0.0), vec3<f32>(1.0));
}

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    if (f32(id.x) >= u.v.x || f32(id.y) >= u.v.y) { return; }
    let p = vec2<i32>(id.xy);
    let b = at(p + vec2<i32>(0, -1));
    let d = at(p + vec2<i32>(-1, 0));
    let e = at(p);
    let f = at(p + vec2<i32>(1, 0));
    let h = at(p + vec2<i32>(0, 1));
    let mn = min(min(b, d), min(f, h));
    let mx = max(max(b, d), max(f, h));
    let hit_min = mn / (4.0 * mx + 1e-5);
    let hit_max = (1.0 - mx) / (4.0 * mn - 4.0 - 1e-5);
    let lobe3 = max(-hit_min, hit_max);
    let lobe = max(-0.1875, min(max(lobe3.r, max(lobe3.g, lobe3.b)), 0.0)) * u.v.z;
    let c = (lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0);
    textureStore(dst, p, vec4<f32>(c, 1.0));
}
