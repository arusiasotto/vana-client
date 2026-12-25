## CMoDist / CMoVuDist chains (ours, 2026-12-24)

- Follows "CMoVuDist hidden hints and put-off copies". VR runs at the Dynamis rampart with mobs using TP moves
  still dropped frames. Per-frame GPU attribution showed 300..1050 hazes a frame, most of them above the batch size,
  each run alone through dist_region, dist_taps, dist_copy, dist_step and dist_fold.
- Offscreen (fx-shot, effect file 3249 started every 4 ticks on both actors, 2310 x 2356, the GPU warmed by six
  draws first), the alone path costs about 27 us per element whatever its size, distance or the resolution: five
  dependent dispatches.
- The cost does not scale with pixels. A cold GPU also clocks down between offscreen frames: a frame with half the
  pixels timed slower than the full one. Timings here are taken after six warm-up draws of the same frame.
- Chains: consecutive elements of a run that are not small and have at most 4 repeats take two dispatches a repeat
  over 128 workgroups, with no indirect arguments:
  - dist_chain_copy: the covered texels of the copy from the scene as it is (dist_copy_value);
  - dist_chain_fan: the fan over the region from the copy (the same four texels dist_slot_sample takes), pixels it
    misses kept as dist_taps keeps them.
  - The regions come from dist_vis, run up front for every element of at most 4 repeats (or per chain when that
    did not run). The region way only; the tap way stays for elements of more repeats.
- A first try made the copy on the fly per region pixel (as dist_batch does), one dispatch a step with the previous
  step's result moved from a spare buffer. It was 2x slower: per-pixel work over large regions, not dispatch count,
  was then the cost.
- Bare dispatch cost (both chain shaders returning at once): about 1.2 us a dispatch. Runs (render pass ended,
  compute pass, write-back pass) cost about 15 us each.
- DIST_SMALL_PX 48 -> 24: a batch works through its elements in one workgroup, so a larger element costs more there
  than in a chain. Effect file 3249, 1246 hazes a draw, total of the effect pass:
  - 2310 x 2356 from (-80, -5, -22): 20.7 -> 13.3 ms (all chained);
  - 1600 x 900 from (-80, -5, -22): 19.3 -> 13.1 ms;
  - 2310 x 2356 from (-70, -8, 0), tiny hazes, most put off: 3.0 -> 3.4 ms (the one case batches won);
  - 2310 x 2356 from (-86, -3.4, -36), regions near full screen: unchanged (pixel bound).
- Uniform slots a frame 4096 -> 16384 and listed elements 16384 -> 32768: a chain takes a slot a repeat, and two
  views of the rampart overran 4096.
- Checked offscreen against the code before the tap way, identical pixel for pixel: Fire III inside and from the
  side (zone 230), effect file 3249 in zone 185 from (-82, -1.6, -35), (-100, -1.6, -70) and the rampart
  (-83.4, -8.9, -17.8), 120 frames each; the same with every element chained (DIST_SMALL_PX 0).
- Open: the runs themselves (about 15 us each, 100..190 a frame at the rampart in VR) are now the larger part.
