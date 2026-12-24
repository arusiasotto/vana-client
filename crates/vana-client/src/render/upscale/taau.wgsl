// Our temporal upscaler (render/upscale/taau.rs), one thread per output pixel: this frame's jittered samples around
// the pixel filtered together, last frame's result fetched along the motion vector, clipped to the samples' colour
// range and blended in. The history's alpha counts the frames it holds.
struct U {
    // Render size, output size.
    sizes: vec4<f32>,
    // This frame's jitter (render pixels), 1 on a reset, the most frames the history counts.
    jitter: vec4<f32>,
};
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var color: texture_2d<f32>;
@group(0) @binding(2) var depth: texture_depth_2d;
@group(0) @binding(3) var motion: texture_2d<f32>;
@group(0) @binding(4) var reactive: texture_2d<f32>;
@group(0) @binding(5) var history: texture_2d<f32>;
@group(0) @binding(6) var samp: sampler;
@group(0) @binding(7) var out_color: texture_storage_2d<rgba16float, write>;

fn luma(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.299, 0.587, 0.114));
}

fn to_ycocg(c: vec3<f32>) -> vec3<f32> {
    return vec3<f32>(
        dot(c, vec3<f32>(0.25, 0.5, 0.25)),
        dot(c, vec3<f32>(0.5, 0.0, -0.5)),
        dot(c, vec3<f32>(-0.25, 0.5, -0.25)),
    );
}

fn from_ycocg(c: vec3<f32>) -> vec3<f32> {
    return vec3<f32>(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
}

// Catmull-Rom through five bilinear fetches (the corners dropped).
fn history_at(uv: vec2<f32>, size: vec2<f32>) -> vec4<f32> {
    let pos = uv * size;
    let tc = floor(pos - 0.5) + 0.5;
    let f = pos - tc;
    let w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    let w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    let w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    let w3 = f * f * (-0.5 + 0.5 * f);
    let w12 = w1 + w2;
    let t0 = (tc - 1.0) / size;
    let t3 = (tc + 2.0) / size;
    let t12 = (tc + w2 / w12) / size;
    var c = textureSampleLevel(history, samp, vec2<f32>(t12.x, t0.y), 0.0) * (w12.x * w0.y);
    c += textureSampleLevel(history, samp, vec2<f32>(t0.x, t12.y), 0.0) * (w0.x * w12.y);
    c += textureSampleLevel(history, samp, t12, 0.0) * (w12.x * w12.y);
    c += textureSampleLevel(history, samp, vec2<f32>(t3.x, t12.y), 0.0) * (w3.x * w12.y);
    c += textureSampleLevel(history, samp, vec2<f32>(t12.x, t3.y), 0.0) * (w12.x * w3.y);
    let w = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return max(c / w, vec4<f32>(0.0));
}

// The history pulled toward the samples' mean until it is inside their box.
fn clip(h: vec3<f32>, lo: vec3<f32>, hi: vec3<f32>) -> vec3<f32> {
    let centre = 0.5 * (hi + lo);
    let half = 0.5 * (hi - lo) + 1e-4;
    let d = h - centre;
    let k = abs(d / half);
    let m = max(k.x, max(k.y, k.z));
    return select(h, centre + d / m, m > 1.0);
}

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    let render = u.sizes.xy;
    let out = u.sizes.zw;
    if (f32(id.x) >= out.x || f32(id.y) >= out.y) { return; }
    let uv = (vec2<f32>(id.xy) + 0.5) / out;
    // Render pixel i saw the point at i + 0.5 - jitter: the output pixel's place in those indices.
    let c = uv * render - 0.5 + u.jitter.xy;
    let base = vec2<i32>(floor(c + 0.5));
    let last = vec2<i32>(render) - 1;
    var sum = vec3<f32>(0.0);
    var wsum = 0.0;
    var near = 0.0;
    var m1 = vec3<f32>(0.0);
    var m2 = vec3<f32>(0.0);
    var lo = vec3<f32>(1e9);
    var hi = vec3<f32>(-1e9);
    var closest = 2.0;
    var at = base;
    for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
            let p = clamp(base + vec2<i32>(dx, dy), vec2<i32>(0), last);
            let s = textureLoad(color, p, 0).rgb;
            // The distance in output pixels: a sample only counts fully at the pixel it lands on, the rest comes from
            // the history as the jitter walks the samples over it.
            let d = (vec2<f32>(base + vec2<i32>(dx, dy)) - c) * out / render;
            let g = exp(-2.29 * dot(d, d));
            near = max(near, g);
            // Bright samples weigh less (no single hot pixel takes the pixel over).
            let w = g / (1.0 + luma(s));
            sum += s * w;
            wsum += w;
            let y = to_ycocg(s);
            m1 += y;
            m2 += y * y;
            lo = min(lo, y);
            hi = max(hi, y);
            let z = textureLoad(depth, p, 0);
            if (z < closest) {
                closest = z;
                at = p;
            }
        }
    }
    let cur = sum / max(wsum, 1e-6);
    // The nearest sample's motion: edges move with the front object.
    let mv = textureLoad(motion, at, 0).xy;
    let prev = uv + mv / render;
    let max_frames = u.jitter.w;
    if (u.jitter.z > 0.5 || any(prev < vec2<f32>(0.0)) || any(prev > vec2<f32>(1.0))) {
        textureStore(out_color, vec2<i32>(id.xy), vec4<f32>(cur, 1.0 / max_frames));
        return;
    }
    let h = history_at(prev, out);
    let mean = m1 / 9.0;
    let sigma = sqrt(max(m2 / 9.0 - mean * mean, vec3<f32>(0.0)));
    // Faster motion trusts the history less.
    let speed = length(mv * out / render);
    let gamma = mix(1.25, 0.75, clamp(speed / 8.0, 0.0, 1.0));
    let box_lo = max(lo, mean - gamma * sigma);
    let box_hi = min(hi, mean + gamma * sigma);
    let hist = from_ycocg(clip(to_ycocg(h.rgb), box_lo, box_hi));
    // Moving, the history is resampled each frame and softens: it holds fewer frames.
    let cap = mix(max_frames, 6.0, clamp(speed / 4.0, 0.0, 1.0));
    let frames = min(h.a * max_frames, cap);
    var alpha = near / (frames + 1.0);
    alpha = max(alpha, near / cap);
    // Effects (particles, flashes) have no motion vectors: they lean on this frame.
    let r = textureLoad(reactive, clamp(base, vec2<i32>(0), last), 0).r;
    alpha = max(alpha, r * 0.8);
    let wc = alpha / (1.0 + luma(cur));
    let wh = (1.0 - alpha) / (1.0 + luma(hist));
    let result = (cur * wc + hist * wh) / max(wc + wh, 1e-6);
    let held = min(frames + near, cap);
    textureStore(out_color, vec2<i32>(id.xy), vec4<f32>(result, held / max_frames));
}
