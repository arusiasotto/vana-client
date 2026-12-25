//! GPU time per frame stage for the F12 overlay (not part of retail): timestamps written between the frame's passes,
//! resolved into a readback buffer and read a few frames later, averaged over 2 s windows.

use std::sync::Arc;
use std::sync::atomic::{AtomicU8, Ordering};
use std::time::{Duration, Instant};

const MARKS: u32 = 96;
const READS: usize = 3;

/// A readback buffer's state: free, its map asked, mapped, or failed.
const FREE: u8 = 0;
const ASKED: u8 = 1;
const MAPPED: u8 = 2;

struct Read {
    buf: wgpu::Buffer,
    state: Arc<AtomicU8>,
    /// The stage each timestamp ends, in order.
    labels: Vec<&'static str>,
    /// Copied into this frame, its map not asked yet.
    copied: bool,
    /// What the frame drew (see [`GpuTime::tag`]).
    tag: String,
}

pub struct GpuTime {
    set: wgpu::QuerySet,
    resolve: wgpu::Buffer,
    reads: Vec<Read>,
    labels: Vec<&'static str>,
    tag: String,
    /// Nanoseconds a tick.
    period: f64,
    /// This window's summed ms by stage, in first-seen order, and its frames.
    sums: Vec<(&'static str, f64)>,
    frames: u32,
    window: Instant,
    /// The last window's mean ms a frame by stage, and their total.
    pub ms: Vec<(&'static str, f32)>,
    pub total: f32,
    /// The first window went to the log; with FFXI_PERF every window does.
    logged: bool,
    log_all: bool,
    /// The slowest frame since [`GpuTime::take_worst`]: its total and stages.
    worst: Option<(f32, String)>,
}

impl GpuTime {
    /// None without timestamps between passes on this device.
    pub fn new(gpu: &super::Gpu) -> Option<Self> {
        let need = wgpu::Features::TIMESTAMP_QUERY | wgpu::Features::TIMESTAMP_QUERY_INSIDE_ENCODERS;
        if !gpu.device.features().contains(need) {
            return None;
        }
        let set = gpu.device.create_query_set(&wgpu::QuerySetDescriptor {
            label: Some("gpu time"),
            ty: wgpu::QueryType::Timestamp,
            count: MARKS,
        });
        let size = MARKS as u64 * 8;
        let resolve = gpu.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("gpu time resolve"),
            size,
            usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC,
            mapped_at_creation: false,
        });
        let reads = (0..READS)
            .map(|_| Read {
                buf: gpu.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("gpu time read"),
                    size,
                    usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                    mapped_at_creation: false,
                }),
                state: Arc::new(AtomicU8::new(FREE)),
                labels: Vec::new(),
                copied: false,
                tag: String::new(),
            })
            .collect();
        Some(Self {
            set,
            resolve,
            reads,
            labels: Vec::new(),
            tag: String::new(),
            period: gpu.queue.get_timestamp_period() as f64,
            sums: Vec::new(),
            frames: 0,
            window: Instant::now(),
            ms: Vec::new(),
            total: 0.0,
            logged: false,
            log_all: std::env::var_os("FFXI_PERF").is_some(),
            worst: None,
        })
    }

    /// A timestamp ending stage `label` (the first of a frame starts it).
    pub fn mark(&mut self, encoder: &mut wgpu::CommandEncoder, label: &'static str) {
        if (self.labels.len() as u32) < MARKS {
            encoder.write_timestamp(&self.set, self.labels.len() as u32);
            self.labels.push(label);
        }
    }

    /// As mark, when `keep` more marks still fit after it (for marks in pairs, which may be left out).
    pub fn mark_within(&mut self, encoder: &mut wgpu::CommandEncoder, label: &'static str, keep: u32) -> bool {
        let room = self.labels.len() as u32 + 1 + keep <= MARKS;
        if room {
            self.mark(encoder, label);
        }
        room
    }

    /// What this frame drew, shown with it when it is the slowest.
    pub fn tag(&mut self, s: String) {
        self.tag = s;
    }

    /// Resolves this frame's timestamps into a free readback buffer; skipped while all are in flight.
    pub fn finish(&mut self, encoder: &mut wgpu::CommandEncoder) {
        let labels = std::mem::take(&mut self.labels);
        let tag = std::mem::take(&mut self.tag);
        if labels.len() < 2 {
            return;
        }
        let Some(r) = self.reads.iter_mut().find(|r| r.state.load(Ordering::Acquire) == FREE && !r.copied) else {
            return;
        };
        let n = labels.len() as u32;
        encoder.resolve_query_set(&self.set, 0..n, &self.resolve, 0);
        encoder.copy_buffer_to_buffer(&self.resolve, 0, &r.buf, 0, n as u64 * 8);
        r.labels = labels;
        r.tag = tag;
        r.copied = true;
    }

    /// After the submit: maps what was copied and takes in what has come back.
    pub fn after_submit(&mut self) {
        for k in 0..self.reads.len() {
            let r = &mut self.reads[k];
            if r.copied {
                r.copied = false;
                r.state.store(ASKED, Ordering::Release);
                let state = r.state.clone();
                r.buf.slice(..).map_async(wgpu::MapMode::Read, move |res| {
                    state.store(if res.is_ok() { MAPPED } else { FREE }, Ordering::Release)
                });
            } else if r.state.load(Ordering::Acquire) == MAPPED {
                let ticks: Vec<u64> = match r.buf.slice(..r.labels.len() as u64 * 8).get_mapped_range() {
                    Ok(v) => bytemuck::cast_slice(&v).to_vec(),
                    Err(_) => Vec::new(),
                };
                r.buf.unmap();
                r.state.store(FREE, Ordering::Release);
                let labels = std::mem::take(&mut r.labels);
                let tag = std::mem::take(&mut r.tag);
                self.take(&labels, &ticks, &tag);
            }
        }
        if self.window.elapsed() >= Duration::from_secs(2) && self.frames > 0 {
            let n = self.frames as f64;
            self.ms = self.sums.iter().map(|(l, s)| (*l, (s / n) as f32)).collect();
            self.total = self.ms.iter().map(|(_, v)| v).sum();
            // The first window always (a check that the timestamps come back); every one with FFXI_PERF.
            if !self.logged || self.log_all {
                self.logged = true;
                log::info!("{}", self.line());
            }
            self.sums.clear();
            self.frames = 0;
            self.window = Instant::now();
        }
    }

    fn take(&mut self, labels: &[&'static str], ticks: &[u64], tag: &str) {
        if ticks.len() != labels.len() {
            return;
        }
        let mut frame: Vec<(&'static str, f32)> = Vec::new();
        for i in 1..ticks.len() {
            let ms = ticks[i].saturating_sub(ticks[i - 1]) as f64 * self.period / 1e6;
            match self.sums.iter_mut().find(|(l, _)| *l == labels[i]) {
                Some(s) => s.1 += ms,
                None => self.sums.push((labels[i], ms)),
            }
            match frame.iter_mut().find(|(l, _)| *l == labels[i]) {
                Some(s) => s.1 += ms as f32,
                None => frame.push((labels[i], ms as f32)),
            }
        }
        let total: f32 = frame.iter().map(|(_, v)| v).sum();
        if self.worst.as_ref().is_none_or(|w| total > w.0) {
            let parts: Vec<String> =
                frame.iter().filter(|(_, v)| *v >= 0.05).map(|(l, v)| format!("{l} {v:.2}")).collect();
            let tag = if tag.is_empty() { String::new() } else { format!("; {tag}") };
            self.worst = Some((total, format!("{total:.2} ms ({}{tag})", parts.join(", "))));
        }
        self.frames += 1;
    }

    /// The slowest frame since the last call, as a line.
    pub fn take_worst(&mut self) -> Option<String> {
        self.worst.take().map(|w| w.1)
    }

    /// The overlay line: total, then each stage over 0.05 ms.
    pub fn line(&self) -> String {
        let parts: Vec<String> =
            self.ms.iter().filter(|(_, v)| *v >= 0.05).map(|(l, v)| format!("{l} {v:.2}")).collect();
        format!("gpu {:.2} ms/frame: {}", self.total, parts.join("  "))
    }
}

/// Other processes on our GPUs (Linux DRM fdinfo): each one's engine time a second over the last 5 s, busiest first.
/// The first call starts the sampling thread; None until it has a window.
#[cfg(target_os = "linux")]
pub fn other_users() -> Option<String> {
    use std::sync::{Mutex, OnceLock};
    static LAST: OnceLock<Mutex<Option<String>>> = OnceLock::new();
    let last = LAST.get_or_init(|| {
        std::thread::Builder::new()
            .name("gpu users".into())
            .spawn(|| {
                let mut before = fdinfo_sample();
                loop {
                    std::thread::sleep(Duration::from_secs(5));
                    let now = fdinfo_sample();
                    let line = users_line(&before, &now, 5.0);
                    if let Some(l) = LAST.get() {
                        *l.lock().unwrap_or_else(|e| e.into_inner()) = Some(line);
                    }
                    before = now;
                }
            })
            .ok();
        Mutex::new(None)
    });
    last.lock().unwrap_or_else(|e| e.into_inner()).clone()
}

/// Engine nanoseconds by (pid, device, client, engine).
#[cfg(target_os = "linux")]
type Fdinfo = std::collections::HashMap<(u32, String, String, String), u64>;

#[cfg(target_os = "linux")]
fn fdinfo_sample() -> Fdinfo {
    let mut out = Fdinfo::new();
    let Ok(procs) = std::fs::read_dir("/proc") else { return out };
    for p in procs.flatten() {
        let Some(pid) = p.file_name().to_str().and_then(|s| s.parse::<u32>().ok()) else { continue };
        let Ok(fds) = std::fs::read_dir(p.path().join("fdinfo")) else { continue };
        for f in fds.flatten() {
            let Ok(text) = std::fs::read_to_string(f.path()) else { continue };
            let field = |k: &str| text.lines().find_map(|l| l.strip_prefix(k)).map(|v| v.trim().to_string());
            let (Some(client), Some(dev)) = (field("drm-client-id:"), field("drm-pdev:")) else { continue };
            for l in text.lines() {
                let Some((k, v)) = l.split_once(':') else { continue };
                let Some(engine) = k.strip_prefix("drm-engine-") else { continue };
                if let Some(ns) = v.split_whitespace().next().and_then(|n| n.parse::<u64>().ok()) {
                    out.insert((pid, dev.clone(), client.clone(), engine.to_string()), ns);
                }
            }
        }
    }
    out
}

/// "name pid engine ms/s" for every other process on a device this one uses, over `secs`.
#[cfg(target_os = "linux")]
fn users_line(before: &Fdinfo, now: &Fdinfo, secs: f64) -> String {
    let me = std::process::id();
    let ours: std::collections::HashSet<&String> = now.keys().filter(|k| k.0 == me).map(|k| &k.1).collect();
    let mut by: std::collections::HashMap<(u32, &str), u64> = std::collections::HashMap::new();
    for (k, &ns) in now {
        if k.0 == me || !ours.contains(&k.1) {
            continue;
        }
        let d = ns.saturating_sub(before.get(k).copied().unwrap_or(ns));
        *by.entry((k.0, k.3.as_str())).or_default() += d;
    }
    let mut v: Vec<_> = by.into_iter().filter(|x| x.1 as f64 / secs >= 0.2e6).collect();
    v.sort_by_key(|x| std::cmp::Reverse(x.1));
    let parts: Vec<String> = v
        .iter()
        .take(6)
        .map(|((pid, engine), ns)| {
            let name = std::fs::read_to_string(format!("/proc/{pid}/comm")).unwrap_or_default();
            format!("{} {pid} {engine} {:.1} ms/s", name.trim(), *ns as f64 / secs / 1e6)
        })
        .collect();
    if parts.is_empty() { "none".into() } else { parts.join(", ") }
}
