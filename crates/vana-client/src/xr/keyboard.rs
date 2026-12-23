//! Keyboard View (ours; config `vr_keyboard`): once the head tilts down past an angle, the game turns see-through below
//! that angle under the horizon (less the area setting), and the runtime's picture of the room (an alpha-blended
//! frame's background) shows the desk and the keyboard there. Only with the head turned within a set angle of straight
//! ahead (the heading VR began with): a look down at a corner of the view leaves the game.

use crate::render::vrblit::Fade;
use glam::{Quat, Vec3};

/// How far past its start the fade runs (degrees).
pub const BAND: f32 = 15.0;
/// How far back up the head comes before the room goes again (degrees): no flicker at the threshold.
pub const HYSTERESIS: f32 = 5.0;
/// How long the room takes to fade in or out (s).
pub const FADE: f32 = 0.25;
/// How long the frame stays alpha-blended after the room has gone (s): the runtime's cameras are not restarted with
/// every glance.
pub const HOLD: f32 = 3.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Keyboard {
    /// The head's tilt that turns it on, and where the fade starts: degrees under the horizon.
    pub start: f32,
    pub from: f32,
    /// The game's opacity past the band (0..1).
    pub keep: f32,
    /// How far left or right of straight ahead the head may turn (degrees).
    pub width: f32,
}

impl Keyboard {
    /// Settings' rows: the angle in degrees (0: off), the game left past the band (percent), how far above the angle
    /// the fade starts (degrees), and how far left or right the head may turn (degrees; 180 anywhere).
    pub fn of(start: u32, keep: u32, area: u32, width: u32) -> Option<Self> {
        let start = start.min(80) as f32;
        let from = (start - area.min(60) as f32).max(-30.0);
        let (keep, width) = (keep.min(100) as f32 / 100.0, width.clamp(5, 180) as f32);
        (start > 0.0).then_some(Keyboard { start, from, keep, width })
    }

    /// One step of how far the room is shown (`level`, 0..1): on once the head tilts past the angle within `width` of
    /// straight ahead (`turn`: degrees off it), off once it is back past either by HYSTERESIS, faded over FADE.
    pub fn step(&self, level: f32, tilt: f32, turn: f32, dt: f32) -> f32 {
        let within = |slack: f32| tilt >= self.start - slack && turn.abs() <= self.width + slack;
        let on = within(0.0) || (level > 0.0 && within(HYSTERESIS));
        let d = dt / FADE;
        if on { (level + d).min(1.0) } else { (level - d).max(0.0) }
    }

    /// The sines of the band's ends.
    fn sines(&self) -> (f32, f32) {
        (self.from.to_radians().sin(), (self.from + BAND).min(89.0).to_radians().sin())
    }

    /// The game's opacity past the band at `level`.
    fn left(&self, level: f32) -> f32 {
        1.0 + (self.keep - 1.0) * level.clamp(0.0, 1.0)
    }

    /// The game's opacity at a room direction (LOCAL space, +Y up) at `level`, as the shader takes it.
    pub fn opacity(&self, dir: Vec3, level: f32) -> f32 {
        let (a, b) = self.sines();
        let s = -dir.y / dir.length().max(1e-6);
        let t = ((s - a) / (b - a)).clamp(0.0, 1.0);
        1.0 + (self.left(level) - 1.0) * t * t * (3.0 - 2.0 * t)
    }

    /// The fade's uniform for an eye turned `rot` with view tangents `tan` (left, right, down, up), at `level`.
    pub fn fade(&self, rot: Quat, tan: [f32; 4], level: f32) -> Fade {
        let [o, du, dv] = dirs(rot, tan);
        let (a, b) = self.sines();
        let v = |d: Vec3| [d.x, d.y, d.z, 0.0];
        Fade { origin: v(o), du: v(du), dv: v(dv), band: [a, b, self.left(level), 0.0] }
    }
}

/// How far the head (turned `rot`) looks down under the horizon, in degrees.
pub fn tilt(rot: Quat) -> f32 {
    let ahead = rot * Vec3::NEG_Z;
    (-ahead.y).clamp(-1.0, 1.0).asin().to_degrees()
}

/// Which way the head (turned `rot`) faces on the level, as `stereo::yaw` gives it, steady when it looks straight down:
/// its top tips forward as its front tips down.
pub fn heading(rot: Quat) -> f32 {
    let h = rot * Vec3::NEG_Z + rot * Vec3::Y;
    (-h.x).atan2(-h.z)
}

/// `a - b` in degrees, both radians, within -180..180.
pub fn turn(a: f32, b: f32) -> f32 {
    let d = (a - b).to_degrees();
    (d + 180.0).rem_euclid(360.0) - 180.0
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
        let k = Keyboard::of(30, 20, 0, 180).unwrap();
        let at = |deg: f32, level| k.opacity(Vec3::new(0.0, -deg.to_radians().sin(), -deg.to_radians().cos()), level);
        assert_eq!(at(0.0, 1.0), 1.0);
        assert_eq!(at(29.0, 1.0), 1.0);
        assert!((0.5..0.7).contains(&at(37.5, 1.0)), "{}", at(37.5, 1.0));
        assert!((at(45.0, 1.0) - 0.2).abs() < 1e-4);
        assert!((at(90.0, 1.0) - 0.2).abs() < 1e-4);
        // Off, or half faded in.
        assert_eq!(at(90.0, 0.0), 1.0);
        assert!((at(90.0, 0.5) - 0.6).abs() < 1e-4);
        assert_eq!(Keyboard::of(0, 20, 0, 180), None);
    }

    #[test]
    fn the_area_starts_the_room_higher_than_the_tilt() {
        let k = Keyboard::of(35, 0, 15, 180).unwrap();
        let at = |deg: f32| k.opacity(Vec3::new(0.0, -deg.to_radians().sin(), -deg.to_radians().cos()), 1.0);
        assert_eq!(at(19.0), 1.0);
        assert!(at(25.0) < 0.9);
        assert!(at(35.0).abs() < 1e-4);
        // The tilt that turns it on is still 35.
        assert_eq!(k.step(0.0, 34.0, 0.0, 1.0), 0.0);
        assert_eq!(k.step(0.0, 36.0, 0.0, 1.0), 1.0);
    }

    #[test]
    fn only_a_head_tilted_past_the_angle_turns_it_on() {
        let k = Keyboard::of(35, 0, 10, 180).unwrap();
        let down = |deg: f32| tilt(Quat::from_rotation_x(-deg.to_radians()));
        assert!((down(35.0) - 35.0).abs() < 1e-3);
        // Level, or 34 degrees down: nothing, however long.
        assert_eq!(k.step(0.0, down(0.0), 0.0, 10.0), 0.0);
        assert_eq!(k.step(0.0, down(34.0), 0.0, 10.0), 0.0);
        // Past it: fades in over FADE.
        let l = k.step(0.0, down(36.0), 0.0, FADE / 2.0);
        assert!((l - 0.5).abs() < 1e-5);
        assert_eq!(k.step(l, down(36.0), 0.0, FADE), 1.0);
        // Back up a little: stays; past the hysteresis: fades out.
        assert_eq!(k.step(1.0, down(31.0), 0.0, 0.1), 1.0);
        assert!(k.step(1.0, down(29.0), 0.0, 0.1) < 1.0);
        assert_eq!(k.step(0.0, down(31.0), 0.0, 0.1), 0.0);
    }

    #[test]
    fn only_a_head_turned_within_the_width_turns_it_on() {
        let k = Keyboard::of(35, 0, 10, 25).unwrap();
        // 40 degrees down, turned 30 degrees: nothing; 20: on.
        let head =
            |yaw: f32, down: f32| Quat::from_rotation_y(yaw.to_radians()) * Quat::from_rotation_x(-down.to_radians());
        let off = |yaw| turn(heading(head(yaw, 40.0)), 0.0);
        assert!((off(30.0) - 30.0).abs() < 1e-3, "{}", off(30.0));
        assert_eq!(k.step(0.0, 40.0, off(30.0), 1.0), 0.0);
        assert_eq!(k.step(0.0, 40.0, off(-30.0), 1.0), 0.0);
        assert_eq!(k.step(0.0, 40.0, off(20.0), 1.0), 1.0);
        // On, it holds to 30 (the hysteresis), not past.
        assert_eq!(k.step(1.0, 40.0, off(29.0), 0.1), 1.0);
        assert!(k.step(1.0, 40.0, off(31.0), 0.1) < 1.0);
        // The heading holds looking straight down, and wraps.
        assert!((turn(heading(head(10.0, 90.0)), 0.0) - 10.0).abs() < 1e-3);
        assert!((turn(170f32.to_radians(), -170f32.to_radians()) + 20.0).abs() < 1e-3);
    }

    #[test]
    fn the_uniform_gives_each_pixel_its_direction() {
        let k = Keyboard::of(30, 0, 0, 180).unwrap();
        let f = k.fade(Quat::IDENTITY, [-1.0, 0.5, -0.8, 0.6], 1.0);
        let at = |u: f32, v: f32| {
            let c = |i: usize| f.origin[i] + f.du[i] * u + f.dv[i] * v;
            Vec3::new(c(0), c(1), c(2))
        };
        assert_eq!(at(0.0, 0.0), Vec3::new(-1.0, 0.6, -1.0));
        assert!((at(1.0, 1.0) - Vec3::new(0.5, -0.8, -1.0)).length() < 1e-5);
        // Turned to look 90 degrees down: the image's middle points at the floor.
        let down = k.fade(Quat::from_rotation_x(-std::f32::consts::FRAC_PI_2), TAN, 1.0);
        let mid = Vec3::from_slice(&down.origin[..3])
            + Vec3::from_slice(&down.du[..3]) * 0.5
            + Vec3::from_slice(&down.dv[..3]) * 0.5;
        assert!((mid.normalize() - Vec3::NEG_Y).length() < 1e-5, "{mid}");
        assert_eq!(down.band[2], 0.0);
        assert_eq!(k.fade(Quat::IDENTITY, TAN, 0.0).band[2], 1.0);
    }
}
