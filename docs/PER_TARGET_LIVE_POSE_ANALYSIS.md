# Per-target live pose analysis

## Product requirement

Pose analysis is a core Tracking capability, not a Coach-only mode. In LIVE and RECORD, every user-selected person target can independently display its pose skeleton and motion metrics. Selecting another target must not replace the first target's pose state.

## Current implementation gap (verified at PR21 head)

- `PoseDetectionEngine.detect` returns only `poses.first` from ML Kit.
- `_analyzeSelectedPose` reads only `_multiTargetSelection.activeTrackId`.
- UI stores one `_poseLandmarks` map and one `_sportsMessage`.
- `ExerciseMotionAnalyzer` already keys repetition state by `trackId`, but only one pose observation is currently supplied.
- The current pose result is associated by bounding-box IoU; this is insufficient for multiple simultaneous targets.

## Proposed implementation

### 1. Per-target inference using ROI crops

Keep the existing ML Kit pose model initially. For each selected, currently visible person track:

1. Crop that track's normalized bounding box from the camera YUV420 frame, with a configurable padding margin and clamping to frame bounds.
2. Convert the cropped YUV420 planes to NV21 using stride-aware sampling.
3. Run pose inference on that crop.
4. Transform crop-local landmark coordinates back into full-frame normalized coordinates.
5. Associate the result only with the originating `trackId`; never match it to another track by global IoU alone.

This uses the current single-person pose detector multiple times on isolated person regions, rather than pretending ML Kit's first pose is a multi-person result.

### 2. Per-target state

Replace the singleton pose state with a map keyed by track ID:

- pose landmarks and confidence
- last successful pose timestamp
- joint-angle/motion metrics
- analysis freshness / unavailable reason
- exercise repetition state (only when the user explicitly enables a Coach exercise profile)

Keep the map independent of `MultiTargetSelection` so switching the focused target does not erase other selected targets' overlays.

### 3. Scheduling and performance

- Process selected visible people sequentially, not concurrently, to avoid camera/ML Kit contention.
- Apply a bounded inference budget: begin with a 250–400 ms per-target interval and a small configurable maximum number of simultaneous pose targets; profile on Galaxy A16 before raising limits.
- Prioritize the focused target, then round-robin remaining selected targets.
- Drop stale pose overlays after 1.5 seconds; never leave frozen skeletons on screen.
- Keep object tracking and face/mask processing independent. Pose inference must not block detector frame processing.
- During recording, use the same scheduler and freshness checks as LIVE.

### 4. Overlay and interaction

- Draw each target's skeleton using its own `trackId` and full-frame coordinates.
- Keep the selected-target bounding boxes and names visible independently of pose availability.
- Show a compact per-target status: pose active, partial/low confidence, temporarily unavailable, or LOST.
- Tapping a target toggles selection; selecting multiple people preserves each pose layer.
- Coach remains a secondary, currently disabled destination. It may consume the same per-target pose stream later; it must not own or gate pose detection.

### 5. Non-human targets

For vehicles and other objects, do not run human pose estimation. Their Tracking detail panel should show trajectory, direction, relative speed (only when calibrated), and motion state. Human skeleton analysis is only valid for person targets.

## Required tests (TDD)

1. RED: a regression test proves two selected person IDs cannot share or overwrite pose landmarks.
2. RED: switching focused target leaves the other selected target's pose state intact.
3. RED: crop transform maps all four corners and interior landmarks correctly back to full-frame coordinates.
4. RED: invalid/out-of-frame/tiny crops are rejected safely.
5. RED: stale pose for one target is cleared without clearing another target's fresh pose.
6. RED: non-person targets never enter the pose inference queue.
7. GREEN: implement ROI crop, coordinate transform, per-track state and fair bounded scheduler until tests pass.
8. REFACTOR: review frame lifecycle, memory, inference serialization, and recording behavior.

## Acceptance criteria

- At least two selected people show independent, correctly positioned skeletons in LIVE.
- The same behavior works while RECORD is active.
- Switching focus does not change either person's track-to-pose association.
- A missing/low-confidence pose hides only that target's skeleton.
- Non-human targets retain generic motion analysis without pose overlays.
- Flutter analyze, full automated test suite, ARM64 release build, and Galaxy A16 physical validation are reported separately. No physical validation is claimed unless performed.

## Constraints

- Do not modify `main`.
- Work only on `feat/per-target-live-pose-analysis`.
- Keep ARM64-only release output; PR13 multi-ABI packaging remains excluded.
- Do not claim completion or ship an APK before automated verification.
