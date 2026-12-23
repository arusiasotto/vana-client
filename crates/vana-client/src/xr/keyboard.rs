//! Keyboard View (ours; config `vr_keyboard`): below an angle under the horizon the game turns see-through, and the
//! runtime's picture of the room (an alpha-blended frame's background) shows the desk and the keyboard there.

use crate::render::vrblit::Fade;
use glam::{Quat, Vec3};

/// How far past its start the fade runs (degrees).
pub const BAND: f32 = 15.0;
/// How long the room stays behind the game after the view last reached the band (s): the cameras are not restarted
/// with every glance.
pub const HOLD: f32 = 3.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Keyboard {
    /// Where the fade starts, in degrees under the horizon.
    pub start: f32,
    /// The game's opacity past the band (0..1).
    pub keep: f32,
}

impl Keyboard {
    /// Settings' rows: the start in degrees (0: off) and the game left past the band (percent).
    pub fn of(start: u32, keep: u32) -> Option<Self> {
        (start > 0).then(|| Keyboard { start: start.min(80) as f32, keep: keep.min(100) as f32 / 100.0 })
    }

    /// The sines of the band's ends.
    fn sines(&self) -> (f32, f32) {
        (self.start.to_radians().sin(), (self.start + BAND).min(89.0).to_radians().sin())
    }

    /// The game's opacity at a room direction (LOCAL space, +Y up), as the shader takes it.
    pub fn opacity(&self, dir: Vec3) -> f32 {
        let (a, b) = self.sines();
        let s = -dir.y / dir.length().max(1e-6);
        let t = ((s - a) / (b - a)).clamp(0.0, 1.0);
        1.0 + (self.keep - 1.0) * t * t * (3.0 - 2.0 * t)
    }

    /// The fade's uniform for an eye turned `rot` with view tangents `tan` (left, right, down, up).
    pub fn fade(&self, rot: Quat, tan: [f32; 4]) -> Fade {
        let [o, du, dv] = dirs(rot, tan);
        let (a, b) = self.sines();
        let v = |d: Vec3| [d.x, d.y, d.z, 0.0];
        Fade { origin: v(o), du: v(du), dv: v(dv), band: [a, b, self.keep, 0.0] }
    }

    /// Whether any of an eye's view reaches the band (its edges, sampled).
    pub fn reaches(&self, rot: Quat, tan: [f32; 4]) -> bool {
        let [o, du, dv] = dirs(rot, tan);
        let (a, _) = self.sines();
        const N: usize = 16;
        (0..=N).map(|i| i as f32 / N as f32).any(|k| {
            [(k, 0.0), (k, 1.0), (0.0, k), (1.0, k)].into_iter().any(|(u, v)| {
                let d = o + du * u + dv * v;
                -d.y / d.length() >= a
            })
        })
    }
}

/// An eye's pixel directions in the room: at uv (0, 0) (the image's top left), and their change across u and v.
fn dirs(rot: Quat, tan: [f32; 4]) -> [Vec3; 3] {
    let [l, r, d, u] = tan;
    [rot * Vec3::new(l, u, -1.0), rot * Vec3::new(r - l, 0.0, 0.0), rot * Vec3::new(0.0, d - u, 0.0)]
}

#[cfg(test)]
mod tests {
    use super::*;

    const TAN: [f32; 4] = [-1.0, 1.0, -1.0, 1.0];

    #[test]
    fn the_game_fades_from_the_start_to_the_band_end() {
        let k = Keyboard::of(30, 20).unwrap();
        let at = |deg: f32| k.opacity(Vec3::new(0.0, -deg.to_radians().sin(), -deg.to_radians().cos()));
        assert_eq!(at(0.0), 1.0);
        assert_eq!(at(29.0), 1.0);
        assert!((0.5..0.7).contains(&at(37.5)), "{}", at(37.5));
        assert!((at(45.0) - 0.2).abs() < 1e-4);
        assert!((at(90.0) - 0.2).abs() < 1e-4);
        assert_eq!(Keyboard::of(0, 20), None);
    }

    #[test]
    fn the_uniform_gives_each_pixel_its_direction() {
        let k = Keyboard::of(30, 0).unwrap();
        let f = k.fade(Quat::IDENTITY, [-1.0, 0.5, -0.8, 0.6]);
        let at = |u: f32, v: f32| {
            let c = |i: usize| f.origin[i] + f.du[i] * u + f.dv[i] * v;
            Vec3::new(c(0), c(1), c(2))
        };
        assert_eq!(at(0.0, 0.0), Vec3::new(-1.0, 0.6, -1.0));
        assert!((at(1.0, 1.0) - Vec3::new(0.5, -0.8, -1.0)).length() < 1e-5);
        // Turned to look 90 degrees down: the image's middle points at the floor.
        let down = k.fade(Quat::from_rotation_x(-std::f32::consts::FRAC_PI_2), TAN);
        let mid = Vec3::from_slice(&down.origin[..3])
            + Vec3::from_slice(&down.du[..3]) * 0.5
            + Vec3::from_slice(&down.dv[..3]) * 0.5;
        assert!((mid.normalize() - Vec3::NEG_Y).length() < 1e-5, "{mid}");
        assert_eq!(down.band[2], 0.0);
    }

    #[test]
    fn a_level_view_reaches_the_band_only_when_its_bottom_does() {
        // A level view sees 45 degrees down at its bottom edge.
        let level = Quat::IDENTITY;
        assert!(Keyboard::of(40, 0).unwrap().reaches(level, TAN));
        assert!(!Keyboard::of(50, 0).unwrap().reaches(level, TAN));
        // Looking 20 degrees down, it sees 65 degrees down.
        let down = Quat::from_rotation_x(-20f32.to_radians());
        assert!(Keyboard::of(60, 0).unwrap().reaches(down, TAN));
        assert!(!Keyboard::of(70, 0).unwrap().reaches(down, TAN));
    }
}
