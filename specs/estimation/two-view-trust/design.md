# Two-view trust — field replay diagnostics

## Scope and current geometry

The two-view path reconciles the regularised nadir and oblique maps, matches their carvable classes, and intersects their silhouettes through the verified millimetre transform. On LiDAR captures, `GrownRegionPlaneRefit` runs the same grow → refit → prune → adopt sequence as the single-view path. Two-view consumes its plane only; the carve, review outline and persisted mask retain the reconciled segmenter map. The grid's global height is bounded by nadir depth where available, with the existing class ceiling. A depth-free production capture still refuses for want of a justified support plane; offline nominal-plane experiments are not device predictions.

The rejected user-tap proposal remains held under Decision 7. Decisions 8–13 retain their geometry and device gates. This amendment implements Req 5 and changes no estimate, calibration, mask, threshold or capture surface.

## Growth diagnostics

`GrownRegionPlaneRefit.Outcome` already measures `seedAreaCm2`, `grownAreaCm2` and `gated`. Areas are measured on the first plane, using one `FoodRegionGrowth.foodAreaCm2` implementation, so before and after are comparable. `Pipeline` records all three on both paths. `FixtureRunner` must copy all three into `MealCalibrationInput.RegionGrowth` on its two-view branch as it already does for single-view. `HarnessCLI volumes` and the accuracy growth log consume that summary; they must receive measured values rather than the summary initializer's compatibility defaults.

No protobuf or persisted outcome schema changes are needed. Optional older device fields retain their existing decoding behaviour. The fix is portable Swift and uses no Apple-only framework or environment-dependent geometry.

## Verification and limits

The synthetic replay scene holds a known food disc on a raised plate. Its single-view and two-view replays share identical nadir inputs. Their complete growth diagnostics must agree, with positive seed area and grown area greater than seed area; the existing test already pins equal adopted planes and verifies the two-view silhouette stays ungrown. Narrow replay of the latest two bread captures and the earlier three weighed-roll captures must retain the same per-class volumes before and after the diagnostic change.

The latest single-view note states 76 g against 54.36 g estimated. The later two-view note states overestimation against 267.30 g estimated and supplies no independent weight. Their photographs show two overlapping slices on the same patterned plate, with the reference card added for Double mode; that is visual evidence, not a gravimetric join. Both outcome rows say `foodSupport`, but same-frame nadir depth under the adopted Double plane integrates to about 478.8 cm³, versus its carved 668.25 cm³. A hull correction alone cannot explain the disagreement with the single-view 135.91 cm³. The required empty-plate and flat-board controls distinguish support selection from depth bias and food density before any production tuning.

The older marble-background notes share a single refused outcome (`1788518831746`): `lidarFitDegenerate`, 2,957 candidate points, zero inliers and an uncomputed residual sentinel. The metadata remains indexed but the fixture is no longer on disk. The note postdates the July gravity conversion fix, so that fix is not evidence of resolution. A fresh Double-mode attempt on that surface must retain the complete nadir inputs and typed outcome; only then can plane geometry be separated from confidence starvation or tracking failure (Req 5.4).
