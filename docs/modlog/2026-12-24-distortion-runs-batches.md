## CMoDist / CMoVuDist runs and batches (ours, 2026-12-24)

- Follows "CMoVuDist repeats: the region way and the tap way". Reproduced in the VR sim in Dynamis - San d'Oria (zone
  185), standing on the rampart at (-83.4, -7.4, -17.8) with no effect in view. The effect pass took 9..17 ms a frame
  (both views, GPU stage means over 2 s), the CPU draw up to 14 ms.
- Cause: hundreds of small distortion elements a frame, up to about 500 a view, each with 1 repeat. They are g001 and
  g012 of effect files 3183..3249, from mob actions in the courtyard about 10 m below, hidden behind the wall. Each one
  ended the render pass, ran its own chain of dependent dispatches and drew its write-back in a new pass.
- Runs: consecutive Dist / VuDist elements in draw order, up to a break, share one compute pass and one write-back
  pass.
  - Screen-size buffers hold the colour and depth the run's fans left, stamped with the run. A pixel stamped with
    another run reads the scene.
  - The run counter (dmeta[0]) is counted on the GPU, because both views go in one submit.
  - Each element first takes its whole region into the run as the scene has it. The write-back then covers what it
    covered before, including a z-writing element's depth at the edges.
  - The write-back skips pixels the run did not stamp.
- Batches: a run's small elements go through dist_batch. One workgroup takes them in turn, with barriers in place of
  dispatches; it has 1024 lanes where the device allows, else 256.
  - Small means at most 4 repeats and an estimated 48 pixels across or fewer, from the last readback. The estimate
    is a speed hint only: both ways draw the same.
  - A repeat reads first and writes after. The fan samples a copy made on the fly: a texel the element's diamond
    covers comes from the scene's taps, any other from the copy as left. The element writes only covered texels and
    reads only the others.
  - A region larger than the lanes can hold (8 pixels a lane) takes the copy, then the fans, as before.
- Hidden elements: before the effects draw, dist_vis works out every small element's region and whether its fan
  passes the depth test anywhere, with one workgroup an element.
  - Depth only comes nearer through the frame: every depth write tests LESSEQUAL, and the always-pass pipelines (sky,
    flares) write none. So an element that fails now draws nothing later.
  - A stretch of such elements in a batch writes only the copy: each texel from the last of them covering it. Their
    taps read no pixel any of them writes.
  - Those that write depth still take their regions in.
- Storage buffers: the copy, the kept copies and the tap cells share one buffer, and the batch list shares the run
  counter's. The region is geometry vec4 17. The compute so still binds 8 a stage, a GLES class device's limit.
- Checked offscreen (fx-shot) against the code before the tap way, identical pixel for pixel in every case:
  - Fire III (zone 230, 200 frames, inside the impact and from the side);
  - effect file 3249 in zone 185, 120 frames each from (-82, -1.6, -35) and (-100, -1.6, -70);
  - each with the size estimate as is and with every element batched;
  - the second 3249 view also under FFXI_LOW_LIMITS (256 lanes).
  The hazes change pixels in 51 frames of that view. With every element marked hidden, those 51 frames differ, so
  the view exercises the split.
- Timed in the VR sim at that spot over 160 s: effect pass at most 5.5 ms, frame at most 8.1 ms, no frame over the
  budget. Offscreen, file 3249 seen from the rampart (1600x900, one view): 0.8..2.3 ms a frame before, 0.4..0.7 now.
