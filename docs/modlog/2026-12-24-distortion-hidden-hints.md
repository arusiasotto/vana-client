## CMoVuDist hidden hints and put-off copies (ours, 2026-12-24)

- Follows "CMoDist / CMoVuDist runs and batches". The rampart stall came back in the VR sim with mobs fighting the
  player in the courtyard. Measured there:
  - about 160 distortion elements a frame skipped the batch, as their size estimate was over 48 pixels; many were
    over 192, so a larger limit does not help;
  - the haze compute took 3.5 ms a frame against 1.3 ms of drawing, latency bound on the one-workgroup hidden path;
  - the real floor was the number of runs (about 150 a frame, both views), each a render pass break and a chain of
    dependent dispatches.
- Hints: dist_vis now runs for every element of at most 4 repeats, not only small ones. It writes, after the batch
  list, the element's serial when it is live and its fan passed the depth test nowhere (or nowhere on screen), else the
  serial inverted. The words come back with the readback; ElemCpu.dist_hidden is set when the hint matches the
  serial, so a reused slot never inherits a hint.
  - An element not live (just born, or not drawn) is never hinted hidden. Hinting it put it a frame late as it
    grew, 1..2 levels off in 11 frames of the court check and 4 of the far one.
  - A live element with an empty region (every drawn triangle off the screen or behind the eye) is hinted hidden.
    At first it was not, so every haze out of view (mobs casting behind the player) took a run of its own each frame.
    Offscreen, file 3249 in the courtyard with the eye on the rampart turned away (2310 x 2356): 49 runs -> 14,
    154 of 266 hazes put off; the court, far, rampart and Fire III checks unchanged pixel for pixel.
  - A hinted-hidden element counts as small (and its run may be put off) only while the eye is outside it (view
    depth beyond its largest scale either way) and it is estimated 256 pixels across or fewer. At first any did: in
    the user's VR run, mobs singing close by (effect files 3203 / 3242 / 3247, one haze of 50 000..190 000
    estimated pixels, the eye inside it) took 17..27 ms of batch keeps in one workgroup. Pixel for pixel the same
    in the Fire III, courtyard and far checks; the rampart turned away still 14 runs, 154 put off.
  - A region over 65536 pixels is not scanned: dist_vis gives each element one workgroup, which walks the region
    until a pixel passes, so a big hidden region took it through every pixel. In the user's VR run, frames with
    12..26 hazes (effects about the player, the eye inside them) spent 35..72 ms there. Such an element counts as
    seen: drawn the usual way (over 128 workgroups), never hinted hidden. Pixel for pixel the same in the Fire
    III, courtyard, far and rampart checks.
- dist_lead: a batch first in its run does its leading hidden stretch (copies and kept copies) over 256 workgroups
  of 256 lanes, one 16x16 tile of the stretch's copy rectangles each, instead of in dist_batch's one workgroup.
  - Each workgroup flags the elements whose rectangle meets its tile and whose diamond may cover it (a conservative
    test with half a texel of margin); each texel walks the flagged elements from the last. At most 1024 elements a
    dispatch.
  - The scene is read straight from the texture there (dist_scene_only).
- Put-off runs: a run whose every element is hinted hidden, of at most 4 repeats, does not break the pass when the
  hint is current and the batch list has room.
  - Z-writing elements draw their depth in place (fs_dist_depth, no colour write, LESSEQUAL).
  - Their copies are put off: done by dist_lead (copies only) after the next run starts, or in a compute pass after
    the last draw, in chunks of 1024.
- Known differences from the code before (neither seen in any check):
  - an element coming out from cover shows one frame late, the age of the hint;
  - a put-off copy reads the scene as the next run finds it, not as it was in place.
- Checked offscreen (fx-shot) against the code before the tap way, identical pixel for pixel: Fire III inside and
  from the side (zone 230), effect file 3249 in zone 185 from (-82, -1.6, -35), (-100, -1.6, -70) and the rampart
  (-83.4, -8.9, -17.8), 120 frames each.
- Timed in the VR sim on the rampart, mobs hitting the player throughout, effect pass per frame, put-off runs off
  then on: mean 1.13 -> 0.82 ms, median 0.90 -> 0.56, top 10 % 3.05 -> 2.19, max 4.75 -> 3.69. Dropping every
  hinted-hidden element (an upper bound, not kept) gave top 10 % 3.78 -> 1.27 ms.
- Open: in the sessions that showed the stall, the first ~50 s after zone-in were CPU bound (update ~4.8 ms, CPU
  ~13 ms a frame); the sim at the same spot shows update ~0.6 ms. Not traced.
