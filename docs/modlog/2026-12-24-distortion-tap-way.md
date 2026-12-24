## CMoVuDist repeats: the region way and the tap way (ours, 2026-12-24)

- Follows "CMoVuDist repeats in compute". Live in VR, an effect with distortion elements next to the camera took the
  effect pass from 1..4 ms to 14..16 ms a frame. That held even with the effect out of sight: the haze barely shows.
- Cause 1: dist_region's box took in the diamond's five points through FUN_1006e7d0's |w| projection. A point behind
  the eye lands mirrored, so the box could span the whole screen, and every repeat's fan ran over all of it.
  - The region is now the fan's drawn triangles only (every point in front of the eye), clipped at the near plane as
    the write-back's rasteriser clips them. A pixel short of the near plane is skipped in the fan for the same reason.
  - No triangle drawn: the element is skipped.
  - The copy reads the scene as stored (8 bits a channel) where the region does not reach.
- Cause 2: with the camera inside the effect, the fans really cover the screen. Each of Fire III's 20 elements runs 10
  repeats, each over every pixel.
  - Only the pixels the next copy samples need the in-between results: its sampler's four taps per covered texel.
  - The tap way, used when the region has more than 4 times as many pixels as the tap cells:
    - dist_taps loads the scene at the tap cells.
    - Per repeat, dist_copy writes the copy and keeps its rect in one of 32 slots; dist_step runs the fan on the
      cells only.
    - After every 32 repeats and after the last, dist_fold runs those repeats' fans over the region, from the kept
      copies, with the sample setup and coverage worked out once per pixel.
  - A tap cell is a screen pixel on an axis the copy holds 1:1, else one of a texel's two taps. So no pixel is computed
    twice where the copy is not squeezed.
  - The region way (the fan over the region each repeat) stays for every other element. There it costs less: the
    regions are small, and each dispatch costs more than its pixels.
  - The depth test against the loaded depth replaces the depth copy. After a z write, a later repeat's test compares
    the fan's z with itself and passes, so testing the loaded depth once gives the same result.
- Checked offscreen (fx-shot 230, Fire III, 200 frames a tick apart, 85 of them with distortion): identical to the
  previous code, pixel for pixel, with the camera inside the impact and from the side.
- Timed (fx-shot at 4000x2040, about two VR eyes; effect pass GPU time on the 85 frames):
  - inside the impact: 29.9 ms before, 15.6 now;
  - from the side: 2.9 ms before, 3.0 now.
- The VR slow-frame log line now counts this frame's distortion draws, their repeats and the other scene-reading draws
  (rings, models, morphs), all views together. The reported VR spikes had another cause: MODLOG "CMoDist / CMoVuDist
  runs and batches".
