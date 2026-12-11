# Failed Experiments

Trace of the encoding experiments that were tried and **reverted** because they did not beat the
baseline. Kept here so we don't re-litigate them.

**Baseline (the bar to beat):** per-endpoint color deltas (6 `le_model`s: one set of red/green/blue
per endpoint), per-strip color predictor selection (exp 11, 8 header bytes), raw top-table reference
(1 `le_model`), index residual mask + per-byte difference (2 `le_model`s), top-table VQ refinement
with two full-assignment Lloyd rounds (exp 15), per-model raw-byte `q_escape` fitted jointly with
the Rice `k` (exp 18, one header byte per model). Measured on the `suite_image` set (74 images):
**1.44:1** average compression ratio (1.4438, byte-weighted 1.3900), 14/14 tests pass. (Before
exp 18 the baseline was 1.4363 / 1.3840 on this suite; before exp 15 it was 1.4341 / 1.3830;
before exp 11 it was 1.4102 / 1.3688.) Superseded: exp 19 (contextual color
models on red/blue, 3 buckets, format v2) was kept — 1.4583 / 1.4151 with 74/74 improved,
CPU decompression neutral, in the shipped tree (extended by a second-level context on endpoint
1's green delta) and mirrored by the GPU kernels.

Splitting the 3 shared color models into one set per endpoint (6 models, +3 model headers in the
stream) beat the 3-model baseline: colors payload −0.41%, total stream −0.105%, average ratio
1.4087 → 1.4102. The endpoint-1 deltas have a different distribution (often wider), so a dedicated
Rice `k` and rank table per endpoint fits better. Kept.

## Summary

| # | Experiment | Result | Ratio | Outcome |
|---|-----------|--------|-------|---------|
| 1 | Average/spread color encoding (6 models) | round-trips, but slower | 1.34:1 (abs) / 1.32:1 (delta) | reverted |
| 2 | Reference zigzag-delta, static Rice | round-trips, but slower | 1.39:1 | reverted |
| 3 | Reference zigzag-delta, dynamic Rice | breaks round-trip | n/a | reverted |
| 4 | Hit-count-sorted top-table + reference delta | round-trips, `reference_bytes` drops but net slower | 1.39:1 | reverted |
| 5 | Reference-delta hypothesis, offline entropy study (exp. 2 revisited, no code change) | no near-0 peak, delta near-uniform | n/a (est. +3.0% on reference payload) | not implemented |
| 6 | Four difference models (per fixed byte / per ordinal of the set mask bits) | round-trips, payload −0.2% but 3 extra rank tables in the header | 1.4056:1 (fixed) / 1.4049:1 (ordinal) | reverted |
| 7 | Cost-aware VQ entry selection + top-table ablation (plan stages 1+2) | round-trips, best +0.9% stream, Rice-k cliffs eat the gain | 1.4230:1 (best of 6 variants) | reverted, target ≥1.50 not reached |
| 8 | Byte-count-first top-table reference (`find_reference`: min differing bytes, popcount tie-break) | round-trips, difference −1.9% but mask +9.1% / reference +2.3% | 1.4055:1 (−0.33%) | reverted |
| 8b | Exp 8 re-run on top of per-strip mask k (the rice-k-cliff enabler) | round-trips, mask increase is *true distribution cost*, not a k cliff — still a loss | 1.4058:1 (−0.31%) | reverted (per-strip mask k not committed, the +0.03% did not justify the code) |
| 9 | Top-block color prediction (vertical predictor after the first scanline) | round-trips, `colors` +5.4% (zigzag-previous is the better predictor for 49/74) | 1.3933:1 (−1.19%) | reverted (format-compatible; kept as a speed lever, see open thread) |
| 10 | Cascading masked top-table, VQ removed (exact ≥ n → 1-byte → 2-byte rounds, mode-resolved) | round-trips; n 2..8 byte-identical; difference +2.15% | 1.4025:1 (−0.54%) | reverted (1-entry floor + regression test kept — fixes the open bug) |
| 11 | Per-strip color predictor: row-above (same zigzag position) vs zigzag-previous, 1 bit/strip in the header, decided by delta energy | round-trips; colors −2.72%; 58/74 improved, worst −0.05% | **1.4323:1** (+1.57%) | **kept — this is the new baseline** |
| 12 | YCoCg-R color encoding (color-space / delta-space / 565-upscaled), measured offline (exp 5 style) | round-trips exact; loses on 71-74/74 images | 1.5298 / 1.5421 / 1.5449 vs 1.5784 baseline | not adopted — the current ΔG/2 decorrelation *is* YCoCg-R depth-matched for 565 |
| 13 | Spatially-smooth VQ codebook + zigzag reference delta (the open-thread "better codebook") | offline study; reference +0.33 bits/block, 85.7% of index transitions are genuinely-different centroids | 1.43 → 1.42 (−0.7%), 73/74 images regress | not adopted — the index surface is inherently wide; lever closed |
| 14 | Sub-byte index-residual structure (nibble split / per-texel mask+values / no-mask 16×2-bit / nibble mask) | offline study; every variant is **more** expensive than the shipped byte mask + per-byte model | n/a (index residual +2.3…+30%, 0/74 win) | not adopted — the byte residual is at its floor; lever closed |
| 15 | Two full-assignment Lloyd rounds appended to the `vq_top_table` refinement (round-count saturates at 2; pure-full is a +0.58% loss, so the 4 adaptive rounds are kept) | round-trips; difference −0.68%, reference +0.70%; 55/74 improved, worst −0.33% | **1.4363:1** (+0.15%) | **kept — this is the new baseline** |
| 16 | 512-entry top table (9-bit raw-Rice reference, format v2) | offline study; difference −6.86% but reference + mask + doubled header net out to +1.41% on the index payload | n/a (est. ≈+0.9% stream, 2/74 win) | not adopted — more centroids buy nothing; lever closed |
| 17 | Per-row color predictor (1 bit/row, the open-thread lead of exp 9/11) | offline study; same color symbols as per-strip, only the flag word differs — a loss on 74/74 | n/a (+0.16…+0.70%, 0/74 win) | not adopted — per-strip (exp 11) is already optimal; lead closed |
| 18 | Per-model raw-byte `q_escape` for static models, searched jointly with the Rice `k` against the histogram (replaces the fixed per-k escape table; one header byte per model) | round-trips; colors −1.19%, 74/74 improved, worst +0.01% | **1.4438:1** (+0.52%) | **kept — this is the new baseline** |
| 20 | Color-pair sliding dictionary: a 1-bit flag + a `ceil(log2(min(pos,256)))`-bit reference to a matching block within the last 256 replaces the six color deltas when the two endpoint colors exactly repeat, plus a per-strip enable flag | round-trips (CPU + GPU); forced version was a net loss (25 improved / 44 regressed), the per-strip version: 44 improved / 5 regressed / 25 flat, the flat ones byte-identical to the baseline | 1.4587 → 1.4654 (+0.46%) avg; 1.4020 → 1.4073 (+0.38%) byte-weighted; best +2.95% (wall2), worst −0.14% (kodim15) | **kept — this is the new baseline** (the per-strip flag turns the forced-match net loss into a net win) |
| 21 | `bc4_index_family` endpoint-range thresholds: 30+ split variants on the 10-image bc4/bc5/bc3 suite (3-family 8/16 → 5/40; also 2- and 4-family splits) | round-trips (CPU + GPU); 10/10 images improved, best −1.04% (bc3 leak-stain alpha), worst −0.02%; 2- and 4-family counts all lose, the 3-family minimum is a wide plateau (t1 4..6 / t2 32..48 all ≥ −0.19%) | bc4 1.1244 → 1.1279, bc5 1.0756 → 1.0772, bc3 2.7149 → 2.7307 (suite averages); stream −0.235% overall | **kept — this is the new baseline for bc4/bc5/bc3** (the 74-image bc1 suite is untouched; the README's "obvious tuning lever" exercised) |
| 22 | 8 x 8 tiles: the 64 streams become an even 8 x 8 tile of the block grid (bounds from one shared helper, `gx` 8/4/2/1 by width, `gy = 64/gx`); same walk inside a tile; the even split keeps the trailing rows of non-tile-multiple images (a breaking stream-format change) | round-trips (CPU + GPU); 62/74 BC1 images improve, worst −2.9% (horizontal-grain wood), best +9%; CPU + GPU decompression inside noise | bc1 1.4676 → 1.4905 (+1.6%); bc4 1.1342 → 1.1351, bc5 1.0995 → 1.0985 (neutral); bc3 2.8199 → 2.8787 (+2.1%) | **kept — this is the new baseline** (tiles replace full-width strips; no header byte / API change, stream layout is versioned by the compressor) |
| 25 | Per-image tile-layout search (all formats) + per-tile local reference alphabet (BC1): trial-encode every `gx` 1..64 and keep the smallest stream; promote the 8/16/32 most frequent references to the front of a permuted global alphabet per tile, exact-size gated by a stream flag | round-trips (CPU + GPU, including a forced-local GPU case); ASan + Metal validation clean; CPU decode inside noise; encoder ~3.2x slower | bc1 1.4907 → 1.4993 (+0.58%); bc4 1.2839 → 1.2876 (+0.29%); bc5 1.0985 → 1.1007 (+0.20%); bc3 4.2240 → 4.2972 (+1.73%) | **reverted** — below the +1.0% combined target and not worth ~700 LoC + 3.2x encoder time; the local alphabet alone contributes ~+0.1% |
| 28 | CPU decode: force-inline `le_decode_symbol` (`BCP_FORCEINLINE`) into every call site instead of dedicated kernels | round-trips; single-thread 1024² best-of-200: BC1 +14% (220.5 vs 213.1 MiB/s) but BC4 −14% (102.7 vs 119.6) and BC5 −10% (117.5 vs 130.4) — the bloated body hurts the bc45/bc1 tile loops (register pressure, I-cache) | n/a (no stream change) | **reverted** — inlining is the compiler's call to make (same principle as the Metal `force_inline` notes in exp 26/27 above); BC1 got dedicated kernels instead (exp 29) |
| 29 | CPU decode: dedicated per-block kernels with a register-resident bit reader (`le_reader`) — BC4 index payload via compact per-context k/q_escape/alphabet tables (`bc4_index_tables`), BC1 color+index via packed model lanes (`bc1_decode_packs`); raw mode inlined in the fast paths, escapes/overruns fall back to the generic decode on the synced stream | round-trips byte-exact; 18000-case differential fuzz vs main (truncations, byte flips, model-region corruption, BC1/4/5) identical; Release + ASan 60/60; single-thread best-of-200: **BC1 193.8 → 255.5 (+32%), BC4 76.8 → 115.5 (+50%), BC5 91.1 → 130.6 (+43%)**; multi-thread 18t: BC1 2033 → 2591, BC4 866 → 1323, BC5 1053 → 1553 MiB/s | n/a (no stream change; reader-only, GPU decoder untouched) | **kept on the cpu_optim branch** — hits the 50% single-thread target on BC4; the kernels make the decode notably harder to follow, so it stays off main while this is foremost a GPU decoding lib; single-threaded benchmark added to `suite_benchmark` |
| 30 | CPU compress: `nearest32` with the best tracked online — per vector group, extract the group minimum (rev64+vpmin chain) and re-scan only the groups whose minimum could beat/tie the running best, dropping the score array | streams byte-identical; BC1 compress 40 → 54 ms — the per-group horizontal-min latency chain gates the rescan branch, serializing the loop; the two-pass form (vector pass stores nothing but the group minimums, scalar pass scans 64 group minimums) is faster and pipelines | n/a | **reverted** — do not re-add the online variant without removing the per-group dependent branch first |
| 31 | CPU compress: `nearest32` two-pass (group minimums + tie-break on tied groups only — the measured tie rate is 0.66 entries/call, and the old selection loop paid a mask popcount for all 256) + the strip encoder reuses the histogram pass's (reference, mask) per block from a `ref_cache` instead of repeating the identical table search | streams byte-identical on 12 cases (bench images, 512² photos, flat/noise/palette synthetics, 16×256 minimum); Release + ASan 60/60; BC1 compress 70 → 31 ms (**2.26x**, 1024², best-of-5); BC4/BC5 unchanged (no top-table search in their path) | n/a (no stream change; encoder decisions untouched) | **kept** — nearest32 now ~300 cycles/call ≈ the NEON op-count floor for a full 256-entry scan; further BC1 gains need either fewer exact searches (algorithm change → ratio impact) or threads (single-threaded project rule) |

---

## 1. Average/spread color encoding

**Idea:** replace the 3 per-endpoint color models with 6 models per channel pair:
`red_avg`/`red_spread`, `green_avg`/`green_spread`, `blue_avg`/`blue_spread`.
- average = `(c0 + c1) / 2`, deltaed against the previous block's average (decorrelate red/blue against the halved green, mirroring the existing green decorrelation).
- spread = `c1 - c0`, deltaed against the previous block's spread.

**Result:** round-trip stays exact, but the ratio regressed.
- Spread as an **absolute** value: **1.34:1**
- Spread **deltaed** against the previous spread: **1.32:1** (marginally worse — the spread delta `Δ(c1−c0) = Δc1 − Δc0` is a *sum of two* independent endpoint deltas, ~2× the variance of the baseline's single endpoint delta, so it Rice-codes worse).

**Why it lost:** for the same 6 color symbols, per-endpoint deltas (each one delta, lower variance) are inherently more compact than one average + one spread (the spread is a second-order difference). You cannot get both the 1.41:1 ratio *and* the per-channel avg/spread split from a 6-symbol average/spread scheme.

**Kept:** the avg/spread split is a valid *derived* statistic — it can be computed from the per-endpoint models in `bcp_get_stats` with zero stream cost. The encoding itself was reverted.

---

## 2. Reference zigzag-delta, static Rice

**Idea:** the top-table reference index is spatially coherent like colors, so encode a zigzag-8 delta
against the previous block's reference instead of the raw reference. Reference is 8-bit, so the
mod-256 zigzag delta fits the same 256-symbol static model (header layout unchanged). Trivial
`prev_reference` state, reset to 0 at the start of each strip (no inter-strip dependency).

**Result:** round-trips, but regressed to **1.39:1**. `reference_k` stuck at **6** on every image
(the same value the raw reference already got).

**Why it lost:** the reference is a **VQ code index** (the *nearest* centroid), not a smooth value.
A single flipped bit in a block's indices can flip *which* centroid is nearest, so the reference
index **jumps around** rather than staying flat. Its delta is not concentrated at 0, and a static
Rice model (one `k` per strip) picks the same `k` it already chose for the raw reference. No win.

---

## 3. Reference zigzag-delta, dynamic Rice

**Idea:** a dynamic (moving-alphabet) Rice model adapts `k` per symbol, which might adapt to the
delta better than a static model that must commit to one `k`.

**Result:** **broke the round-trip** (10/10 tests failed, indices corrupted).

**Why it lost:** the stream's model load path (`load_static_model`) always rebuilds a *static* model
on decode, but the encoder's *dynamic* model promotes its moving alphabet per symbol — the two
diverge and the decoded reference comes out wrong. Fixing it requires reworking the save/load path
for a component where the static version (exp. 2) already shows no benefit. Dead end without a much
larger change.

---

## 4. Hit-count-sorted top-table + reference delta

**Idea (yours):** the final table is emitted in *cluster* order by `vq_top_table`, not hit-count.
Sort the table most-used-first, then reuse the reference delta.
- **Confirmed:** reordering the *raw* reference is a wash — `le_static_model_init` builds its Rice
  alphabet sorted by *frequency*, so permuting the table only permutes identical histogram bins →
  identical bits. Only the *delta* can benefit.
- **Confirmed:** the sort *does* reduce `reference_bytes` (common centroids cluster at low, nearby
  indices → smoother index surface → sparser delta): `metal.png` 68967→68063, `brick2.png`
  68755→67594, `grass1.png` 69051→68645.

**Result:** round-trips, but still **1.39:1** — below the 1.41:1 baseline. `reference_k` still 6.

**Why it lost:** the reference is not spatially coherent (see exp. 2). Hit-count ordering smooths the
*frequency* layout, but the underlying *spatial* VQ discontinuities dominate, so the delta
distribution is still too broad for static Rice to beat the raw reference. No codebook ordering can
fix that.

---

## 5. Reference-delta hypothesis, offline entropy study

**Idea:** revisit of exp. 2's hypothesis, this time measured without touching the encoder:
"the reference is spatially coherent for the same reasons as colors — adjacent blocks usually
cluster on the same or a near centroid, so a zigzag-8 delta from the up-neighbor collapses the
rank histogram to a near-0 peak (reference_k 5–6 → 0–1, i.e. ~8 bits down to 2–4), with trivial
decoder state (last reference) and no inter-strip dependency."

**Method:** replicated the full pipeline (stb load → `STB_DXT_HIGHQUAL` → `build_top_table`)
on the 54-image / 2,834,432-block corpus, computed the per-block reference map, and measured
the entropy of three symbols: raw reference, zigzag-8 mod-256 delta against the scan-previous
reference (per-strip seed 0, encoder semantics), and zigzag-8 delta against the *spatially*
up-neighbor (the literal reading of the hypothesis).

**Result:**

| predictor | bits/block |
|---|---|
| raw reference (current) | 7.49 |
| scan-previous delta | 7.72 (+3.0% on the reference payload) |
| spatial-up delta | 7.92 |

- Only **7.1%** of deltas are zero (0.3–30% per image); **17.6%** have |Δ| > 127 and wrap in the
  mod-256 zigzag. The delta histogram is near-*uniform*, not a near-0 peak.
- The spatial-up variant is *worse* than the scan-previous one — the conclusion holds under
  either reading of "up-neighbor".
- Consistent with exp. 2's full-encode result (1.41:1 → 1.39:1): the reference is ~22% of the
  stream, so +3% on it is ≈ −0.6% overall.

**Why it lost:** the top table is ordered by *frequency rank*, not bitmap similarity. Adjacent
blocks do have similar index bitmaps — but that similarity is already captured by the
mask+difference pipeline. A 1–2 bit change in a bitmap moves the nearest centroid to a
*different rank*, and rank adjacency is uncorrelated with bitmap similarity, so the reference
*rank* sequence is near-uniform to begin with (7.49 of the 8-bit maximum: ≤0.5 bits of
redundancy) and differencing it only re-scatters it. Two additional constraints: `reference_k`
is the model *precision*, not the per-symbol cost (a near-uniform 256-symbol model costs
≈7.9 bits at any k, so "2–4 bits" was unreachable), and `LE_ALPHABET_SIZE = 256` caps the model
alphabet, so an exact 9-bit delta is impossible without modifying lite_encoding.

**Outcome:** not implemented; the raw reference stays.

---

## 6. Four difference models (one per non-zero byte)

**Idea:** replace the single `table_difference_model`, shared by all 4 bytes of the indices residual,
with 4 static models so each can specialize on a narrower byte distribution (and thus pick a better
`k`). Two variants were measured:
- **Fixed position:** model `j` encodes byte `j` of the indices (LSB→MSB).
- **Ordinal:** model `j` encodes the `(j+1)`-th *non-zero* byte — the first differing byte always
  uses model 0, the second model 1, etc. (the model index follows the set bits of the mask in
  LSB→MSB order, on both the histogram and the encode/decode side).

Both variants keep the same stream framing (the header grows from 6 to 9 static models) and
round-trip byte-exact, all 11 tests pass.

**Result:** loses on both ratio and speed (`suite_image`, 74 images).
- Fixed position: average ratio 1.4087 → 1.4056 (**−0.22%**); `difference_bytes` −0.27% (smaller on 74/74).
- Ordinal: average ratio 1.4087 → 1.4049 (**−0.27%**); `difference_bytes` −0.21%; **0/74 images improve**.
- Decompression (ground.png 1024², 18 threads): ≈2497 → ≈2447 MB/s (**≈−2%**).

**Why it lost:** the four bytes of the residual are near-identical in Rice terms. The single model
already picks `k=4` on 66/74 images, and the split models land on the same `k` for 59/74 (fixed
variant: bytes 0/3 are `k=4` on 69/74 each; only bytes 1/2 occasionally drop to `k=3`, one image
each to `k≤2`). Specialization therefore saves at most ≈0.2% of the `difference` payload, while the
stream header grows by 3 extra rank tables (`2 + num_symbols` bytes each, up to 258) — ≈+450 B per
image (ground.png: 397,536 → 397,988 B), which outweighs the gain. Small 512² images suffer most
(−0.5%): the header is a bigger share of their stream. Decompression loses ≈2% because the hot
decode loop now selects among 4 models with divergent `k` values, with no bitstream savings to pay
for it.

**Kept:** nothing. The baseline single `table_difference_model` stays.

---

## 7. Cost-aware VQ entry selection + top-table ablation (plan stages 1+2)

**Idea:** the residual is the whale: difference ~21.2 bits/block, reference ~8.3, incompressible).
- **Stage 1 (selection):** after the SIMD `nearest32` scan, among the entries within 4 popcount of the nearest, pick the one minimizing the expected coded cost = mask bits + differing-byte bits under the static models; ties broken by fewest differing bytes, then cheapest reference, then lower index. The `init_static_models` pass uses a flat proxy (8 bits/byte, 1 bit per set mask bit) because the models do not exist yet, and the reference/mask/difference histograms get +1 Laplace smoothing so every symbol the compress pass can pick is present in the saved model (zero-count symbols are not stored in the stream).
- **Stage 2 (table):** ablate the `vq_top_table` refined (chimera) centroids against the exact top-256 patterns, plus a top-256-minus-singletons variant.

**Result:** 74-image suite, six completed variants, 11/11 round-trip on all of them:

| top table | entry selection | avg ratio |
|---|---|---|
| vq refined (current) | cost-aware + reference tie-break | 1.3999 |
| vq refined (current) | cost-aware | 1.3985 |
| vq refined (current) | cost-aware + two-pass init | **1.4230** |
| exact top-256 | cost-aware + reference tie-break | 1.3953 |
| exact top-256 | cost-aware | 1.3931 |
| exact top-256 | cost-aware + two-pass init | 1.4178 |

Baseline 1.4102. Target ≥ 1.50 (expected 1.52–1.57). Best combo = +0.9%. Per-image guard: 0 of 74 regressed > 1%.

**Why it lost:**
- The difference payload only dropped ~4% (metal.png: 165961 → 159559 B) vs the plan's expected 21.2 → 16–17 bits/block (−22%): the ±4-popcount window mostly re-orders same-byte-count candidates, and these textures rarely have a byte-sparse neighbor within 4 flips.
- **Rice-k cliff:** the selection shifts the emitted symbol distributions and flips the globally-minimized `k` (metal.png: reference_k 6→5, mask_k 1→2) → reference +11% (64006 → 71147 B) and mask +8% (23891 → 25800 B), eating the difference gain. A two-pass init (model fitted to the actually-emitted distribution) recovers most of it (1.4230), but the plan's ~10% expectation was built on a difference drop ~5× bigger than what the window can deliver.
- **Stage 2 has no lever:** the exact table covers more blocks exactly (zero-residual 4.1% → 6.3% suite-wide) but the refined centroids are closer on average for the rest (avg nearest popcount 5.36 → 5.59, difference bytes 86685 → 87851 with two-pass init) — the exact variant is slightly worse in every selection row (−0.3 to −0.5%). The refinement stays as-is, and the plan's "gated" variant is vacuous: a majority-vote centroid move always decreases total Hamming distance by construction.

**Open bug found (fixed in the exp 10 cleanup — see below):** the top table can come out **empty**. `vq_top_table` drops clusters with sampled count ≤ 1; on small random images (512 blocks; reproduced on 1 of 20 splitmix32 seeds, e.g. seed `0x296969A4`) no cluster survives → `top_table_size = 0` → compress writes header byte `(uint8_t)(0−1) = 255` ("256 entries") but zero entries, corrupting the stream layout; `bcp_decompress_bc1` then asserts (`stream.length > strip_offset`) in test builds and reads past the end of the stream with asserts off. The minus-singletons ablation triggers it deterministically (≥ 256 unique patterns → all top-256 are singletons → all dropped). Fixed: a 1-entry floor in `build_top_table` plus the `top_table_empty_floor` regression test (kept from exp 10).

**Kept:** (1) the Rice-k cliff is a standing constraint on any future selection experiment: static Rice `k` is a global cliff, so any selection that skews the emitted reference/mask/byte distribution must re-fit the models to the emitted distribution (two-pass init) or accept the cliff; (2) refined centroids ≥ exact patterns, `vq_top_table` stays; (3) the empty-table bug above.

**Outcome:** reverted; the 1.4102 baseline stands. The plan's stages 1–2 are shelved, stage 3 (spatially adaptive codebook, format v2) remains gated pending approval. The incompressible reference (~16% of the 1024-class stream) is still the biggest untapped component, and a better (spatially aware) codebook remains the most promising lever.

---

## 8. Byte-count-first top-table reference

**Idea:** in the histogram and compress passes, replace the `nearest32` (min popcount) selection with
`find_reference`: traverse all top-table entries and pick the one with the fewest differing **bytes**
(popcount of the 4-bit mask), tie-broken by popcount, then by the larger entry value, then by the
lower index (nearest32's final tie-breaks). Rationale: the stream writes one full byte per
differing byte, so a low-popcount difference spread across 4 bytes (4 mask bits + 4 bytes) is
pricier than a higher popcount concentrated in 1 byte (1 mask bit + 1 byte). Structurally simpler
than exp 7: no model cost in the selection, no window, no two-pass init. The decoder is untouched
(it decodes the reference from the stream), and both encoder passes share one deterministic rule, so
the static models fit exactly the emitted distribution.

**Result:** 74-image suite, 11/11 round-trip, average ratio **1.4055:1** (baseline 1.4102, **−0.33%**).
52/74 images regressed > 0.05%, 15 improved, 7 flat. Worst: kodim10 −1.61%, woodplanks2 −1.38%,
kodim07 −1.33%. Best: wall3 +0.75%, rustywall2 +0.55%, grass1 +0.50%. Decoder throughput unchanged
(≈2760 → ≈2702 MB/s, run noise). Encoder suite wall time 8.1 → 10.1 s (scalar 256-entry scan;
immaterial).

Component payloads, whole suite (static header excluded):

| component | baseline | new | Δ | Rice k (mean) |
|---|---|---|---|---|
| difference | 6694405 B | 6565684 B | **−1.92%** | 3.88 → 4.81 |
| mask | 1124320 B | 1226779 B | **+9.11%** | 1.14 → 1.57 |
| reference | 2721337 B | 2783438 B | **+2.28%** | 5.65 → 5.80 |
| colors | 5888190 B | 5888190 B | +0.00% | untouched |

**What the hypothesis got right:** the difference component *did* drop, exactly as intended (fewer,
cheaper differing bytes; `difference_k` rose but the byte count fell more). On texture images
(grass1, ground, wall3, rustywall2) the difference drop (−2.2 to −3.8%) outweighed the other
increases and the ratio improved.

**Why it still lost:** the selection also moves the *other two* components, whose Rice cost is
**value-based**, not structure-based:
- **Mask +9.1%:** the mask symbol is Rice-coded by its *value* 0..15, not by its popcount. A
  1-byte difference in the MSB byte is mask 8 — structurally sparse but value-large. The shift to
  byte-sparse winners flattens the mask value distribution, so `mask_k` rose on most images
  (e.g. 1→2 on kodim10/09, wall2) and the whole component got pricier *despite* fewer bytes
  following the mask.
- **Reference +2.3%:** byte-sparse winners are systematically *rarer* table entries (the table is
  ordered by frequency rank, which is uncorrelated with byte sparsity), so emitted reference values
  shifted upward and `reference_k` rose 5→6 on 11 images. Near-uniform 8-bit symbols cost ≈1 bit
  more per raised `k` (cf. exp 5).
- On photograph-like images (kodim*, walls, wood) the mask + reference increases (≈165 KB
  suite-wide) outweigh the difference gain (≈129 KB) → 52/74 regress.

**Kept:** the standing lesson sharpens: a structural proxy for the per-block cost (popcount, byte
count) is only monotone with the *difference* component. Because the mask and reference costs are
value-based Rice, any selection rule that is not the actual model cost moves those two
distributions away from where the popcount rule left them. No free lunch from a single scalar key;
the model-cost-aware selection of exp 7 remains the only variant that was net-positive. (See 8b:
the per-strip mask k enabler did not change the verdict.)

**Outcome:** reverted; the 1.4102 baseline stood until the per-strip mask k of 8b was kept (1.4106).

---

## 8b. Exp 8 re-run with per-strip mask k

**Context:** between 8 and 8b the stream gained a change, later **not committed** (the +0.03% gain did not justify the code): a per-strip Rice `k` for the mask
model (the alphabet stays image-wide; the k is stored RLE'd against the image-level k, 1 B for a
stationary image; the strip stays 4-aligned). This kills the *k-cliff* failure mode for the mask:
each strip's k is the exact argmin of its own emitted mask distribution. Measured alone on the
popcount selection: **1.4102 → 1.4106 (+0.033%)**, mask payload −0.45%, 13 images improved, 0
regressed. Kept.

**Idea:** re-run exp 8 (byte-sparse `find_reference` selection) on top of that. Exp 8's mask loss
was +9.11%, partly attributed to the image-wide `mask_k` flipping 1→2; with per-strip k, only the
strips that genuinely need a different k should pay, so the hope was that the mask increase would
collapse and the net would flip positive (difference was already −1.92%).

**Result:** 74-image suite, 11/11 round-trip, average ratio **1.4058:1** (−0.31% vs 1.4102).
51/74 regressed > 0.05%, 15 improved, 8 flat — the same loss profile as exp 8. Components:

| component | exp 8 | 8b | Δ | k (mean, image-level) |
|---|---|---|---|---|
| difference | −1.92% | −1.92% | unchanged | 3.88 → 4.81 |
| mask | +9.11% | **+8.84%** | only −16 KB recovered | 1.14 → 1.57 |
| reference | +2.28% | +2.28% | unchanged (its k is still image-wide) | 5.65 → 5.80 |

**Why it still lost — the mask increase was never a k cliff:** per-strip k recovered only ~16 KB
of the ~102 KB mask increase. The Rice bit cost of a *mid-range* mask value is nearly k-invariant
(value 1: k=1 costs 3 bits, k=2 costs 3; value 8: k=1 costs 5, k=2 costs 4) — the 1→2 flip
roughly cancels itself. The +8.8% is **true distribution cost**: byte-sparse selection
systematically scatters the mask *value* distribution (a 1-byte difference in any of the 4 bytes
is one of values 1/2/4/8, a flatter mid-range shape than the popcount rule produced), and no k
choice, per image or per strip, prices that shape cheaper. The reference +2.3% (rarer entries →
larger values) is untouched by mask-only per-strip k, and extending per-strip k to the reference
could at best recover the small k-cliff slice of it — the arithmetic still nets a loss
(−129 KB difference gain vs ~+145 KB mask + reference) on any variant of this selection.

**Kept:** (1) the per-strip mask k was measured net-positive (+0.033%) but was **not committed** — the gain
did not justify the added stream format + decoder state; (2) the generalization of the exp 8 lesson: a selection rule
that reshapes a value-based Rice distribution pays for the *shape*, not just the scale — per-strip
k removes the scale cliff but cannot remove a flatter shape. The selection frontier (exp 7 cost-aware,
exp 8 byte-sparse, 8b) is now closed for structural keys: only the actual model cost is monotone
with the actual cost, and that variant (exp 7) was shelved for process reasons, not measured ones.

**Outcome:** the `find_reference` selection is reverted; the per-strip mask k was not committed. Current
baseline: **1.4102**.

---

## 9. Top-block color prediction (vertical predictor after the first scanline)

**Idea:** after the first scanline of each strip, predict each block's endpoint colors from the
spatial block *above* (`y−1`, same `x`) instead of the zigzag-previous block. The first scanline
keeps the current behavior (zigzag-previous, strip seed at the start). The row above is already
decoded when a row is processed (rows go top to bottom within a strip), so the change is a
3-site one-liner (`(y == start_y) ? &previous : block_above` in the histogram, compress, and
decompress passes): no stream-format change, no header change, no inter-strip dependency.

**Motivation:** with the zigzag-previous predictor, each block depends on the *preceding* block —
a serial chain of `width_blocks × strip_width` per strip. With the top-block predictor every block
depends only on the row above, so a whole row decodes in parallel: the per-strip serial depth
falls from `width×rows` to `rows` (1024 → 4 for a 1024² strip, 256× shallower), a structural win
for the GPU compute-shader decompression.

**Result:** 74-image suite, 11/11 round-trip, average ratio **1.3933:1** (baseline 1.4102,
**−1.19%** simple; byte-weighted 1.3688 → 1.3431, **−1.88%**). 49/74 images regressed, 25 improved.
The `colors` payload is the whole story: **5,888,190 → 6,203,938 B (+5.36%)**; reference/mask/
difference are untouched. Mean color-model k: green 2.15→2.35 / 2.34→2.53 (slightly wider
delta shape), red/blue flat.

By image class (ratio, colors_bytes):

| class | n | ratio | Δ | colors Δ |
|---|---|---|---|---|
| Wood scans | 20 | 1.4846 → 1.5146 | **+2.0%** | −4.2% |
| kodim photos | 24 | 1.4191 → 1.3796 | **−2.8%** | +8.8% |
| other textures | 30 | 1.3534 → 1.3234 | **−2.2%** | +6.0% |

Decompression (ground.png 1024², 18 threads, means of repeated runs): ≈2733 → ≈2765 MiB/s
(**+1.2%** — the multithreaded CPU path mostly hides the shorter serial chain; the structural
win is the 256× shallower per-strip dependency, which matters for the GPU shader).

**Why it lost:** for this suite the horizontal-neighbor delta is the better color predictor on
average. Adjacent 4×4 blocks share more of their 565 endpoint color along the row than along the
column (kodim photos, walls, roofs: +6–9% colors payload), and only textures whose features run
*vertically* (the Wood scans) benefit enough to pay it back (−4.2% colors). Colors is ≈22–33% of
a stream, so a +5.4% payload increase is a net −1.2% ratio — the same distribution-cost logic as
exp 1: changing the predictor reshapes what the Rice models carry, and here the shape got wider.

**Kept:** nothing in the stream. The change was fully format-compatible and is preserved as a
patch (`plans/exp9_topblock_predictor.patch`) for re-application if decompression throughput
becomes the objective (known cost: −1.2% size). See also the open thread on the per-row variant.

**Correction (2026-10-04, found while implementing exp 11):** the "spatial block above (y−1, same x)"
in this experiment was actually the block of the row above at the **same zigzag position** — visually,
the horizontally *mirrored* column of the previous row — not the directly-above block. The patch was
never committed (the `plans/` folder was cleaned up), so this was proven by measurement instead: with
the documented class partition (20 `Wood_0x` scans) the same-zigzag-position reference reproduces the
documented **−4.2%** wood class delta exactly (−4.21%), and the class baselines (1.4846 / 1.4191 /
1.3534 / 1.4102) and the 5,888,190-byte colors payload all match the current tree. The truly
spatial directly-above reference is *far* worse on this suite (all-top: kodim +45.7%, wood +7.6%,
+20.7% overall) — it is the zigzag-column reference that is cheap on the plank scans, because the
grain follows the zigzag columns. Consequence: exp 9's "−1.2% size" price tag applies to the
zigzag-column reference, not to the spatially-vertical one.

**Outcome:** reverted as an *all-or-nothing* predictor; its reference (same zigzag position) is the
winner of the per-strip decision of exp 11, which is kept.

---

## 10. Cascading masked top-table (VQ pass removed)

**Idea (yours):** drop the `vq_top_table` refinement pass (it doesn't bring anything) and instead fill the
top table with a cascading series of hashmap rounds, each keeping only patterns used at least n times
(n an encoder-only knob, tested 2..8):
1. **Exact round:** hash all block indices, keep the most frequent full patterns with count ≥ n (top 256 by count).
2. **If the table is not full** (likely for sparse textures): 4 rounds with one byte masked off of the
   hash key (`0x00FFFFFF`, `0xFF00FFFF`, `0xFFFF00FF`, `0xFFFFFF00`), same threshold, most frequent first.
3. **If still not full:** 6 rounds with two bytes masked off (all byte-pair combinations, `0x00FF00FF`-style).
   The cascade stops as soon as the table is full; a table with fewer than 256 entries is valid.
Each masked pattern is resolved to its **most frequent concrete index** (per-pattern mode, via a second
rehash of the same hashmap: the mode's blocks get a zero residual instead of one differing byte; tie-break
by the higher value, same convention as `nearest32`), and candidates are deduped against the current
table. Rounds are factored into one `collect_top_table_round` function. A **1-entry floor** (the single
most frequent exact pattern) guards the documented empty-table corruption. Histogram and decompression
passes untouched; stream format and `packed_bc1_maxsize` unchanged.

**n sweep (2..8):** all values produced **byte-identical streams** on the 74-image suite (the pattern
histograms are heavy-tailed enough that the top-256 selection is stable for any threshold below the
256th pattern's count) — n has no measurable effect on this suite, only small/sparse images would feel it.
Default shipped at n = 2 (closest to the old "top 256 whatever the count" behavior).

**Result:** 74-image suite, 13/13 round-trip, average ratio **1.4025:1** (baseline 1.4102, **−0.54%**).
70/74 images regressed, 4 improved (Wood_03 +4.95%, Wood_04 +4.21%, sky +0.07%, kodim07 +0.05%), 0 flat.
Worst: wall2 −4.56%, bigsand −2.94%, Wood_15 −2.86%, Wood_14 −2.85%, roof_tiles −2.68%.

Component payloads, whole suite (static header excluded):

| component | baseline | new | Δ | Rice k (mean) |
|---|---|---|---|---|
| colors | 5888190 B | 5888190 B | +0.00% | untouched |
| reference | 2721337 B | 2703547 B | −0.65% | 5.65 → 5.62 |
| mask | 1124320 B | 1100670 B | −2.10% | 1.14 → 1.04 |
| difference | 6694405 B | 6838463 B | **+2.15%** | 3.88 → 3.96 |

Top table: mean size 226 → 255 (VQ used to prune clusters; the cascade fills to 256 almost always).
Ground.png stream: 397616 → 399092 B. Decoder throughput ≈2767 → ≈2650 MiB/s (run noise; the decode
path is untouched). Encoder: slower, as expected (up to 11 masked hashmap passes + 10 mode-resolution
passes over the blocks, vs the VQ's 4 jittered-sampled nearest32 rounds).

**Why it lost:** the same mechanism exp 7's stage-2 ablation measured: the VQ majority-vote centroids are
*strictly closer* than the exact patterns to the blocks that don't match a pattern exactly (average
nearest popcount 5.36 refined vs 5.59 exact). The cascade's entries are real, existing patterns: the
blocks that equal one get a zero residual, but that population is already well served by the current
top-256, and the *residual* population — the majority of blocks, `difference` ≈ 40% of the payload — is
systematically farther from a real pattern than from a bit-majority centroid. The +2.15% difference
increase (≈ +144 KB suite-wide) outweighs the mask −2.10% (−24 KB) and reference −0.65% (−18 KB)
improvements. The coarse-fill slots (mean table 226 → 255) also replace VQ's chimeras, which were the
closer match for exactly those blocks. One implementation note: the survivors bubble (carried over from
the old top-table code) packs entries at the *back* of the array; the first implementation read them from
the front, so every cascade round silently produced 0 survivors and the table collapsed to the floor —
caught by the `top_table_masked_patterns` regression test, fixed with a full array reversal.

**Kept:** the 1-entry floor + the `top_table_empty_floor` regression test — this is the fix for the open
empty-table bug from exp 7 (independent of the cascade), re-applied to the reverted `build_top_table`.
The `top_table_masked_patterns` test went with the cascade.

**Outcome:** reverted; the 1.4102 baseline (VQ top table + 1-entry floor) stands. The 3-byte-off round
was never shipped (left out on purpose, per the doubt raised before implementing). The open "better
codebook" thread stands unchanged: this experiment rules out *coarser exact patterns* as the lever; the
measured lever remains smarter (spatially aware) centroids.

---

## 11. Per-strip color predictor (row-above at the same zigzag position)

**Idea (yours, the per-strip refinement of exp 9 / the open thread):** in the pre-histogram pass, per
strip, decide which color predictor is cheaper — zigzag-previous (the baseline) or the block of the row
above at the **same zigzag position** after the first scanline (the reference exp 9 actually used, see
its correction note) — and store **one bit per strip** (8 bytes, little-endian, in the header after the
strip seed). Histogram, compress, and decompress all use the chosen predictor per strip. The first
scanline of every strip is always predicted from the strip seed via the zigzag chain (identical for both
predictors, it cancels in the comparison).

**Decision rule:** total absolute magnitude of the six color deltas each predictor would emit for the
strip (decorrelated green/red/blue, both endpoints) — the `color_delta_energy` helper. A branchless
`abs32` here shipped with a signed/unsigned shift bug (`u >> 31` on a `uint32_t` is a *logical* shift;
the trick needs the all-ones mask, so it was rewritten with an arithmetic shift) that wrapped every
negative delta to ~2³² and made the decision garbage (measured 1.34:1, k-cliffs everywhere) before the
fix. With correct magnitudes the rule is a good proxy for the exact Rice cost: the fixed-point optimum
(per-strip argmin under the fitted mixture model, iterated) lands within 0.01% of the energy rule on the
suite, so the cheap rule is what ships.

**Result:** 74-image suite, 13/13 round-trip, average ratio **1.4323:1** (baseline 1.4102, **+1.57%**;
byte-weighted 1.3688 → 1.3822, total stream bytes −0.96%). Colors payload **5,888,190 → 5,728,137 B
(−2.72%)**; reference/mask/difference untouched. Per image: **58 improved, 15 flat, 1 regressed**
(worst: kodim14 −0.052% — the 8-byte header overhead on a stream where no strip switches; best:
Wood_05 +6.93%). Wood scans +2.7…+6.9% each, kodim photos mostly +0.1…+2%, roof_tiles +4.6%, metal
+1.5%, wall2 +2.3%. Decompression throughput unchanged (≈2730 → ≈2729 MiB/s, run noise); encoder
gains one extra pre-pass over the blocks.

**Why it won where exp 9 lost:** exp 9 applied the zigzag-column reference to *every* strip; here only
the strips where it is actually cheaper pay for it. The gain comes almost entirely from the plank/wood
textures, whose grain follows the zigzag columns (the same-zigzag-position row-above is an exact or near
exact match there); photo-like images keep zigzag-previous on (nearly) every strip, so their distribution
— and the fitted Rice `k` — barely moves (no exp-8b-style shape cost). A model fitted to the mixture
still fits the *emitted* distribution exactly, the standing lesson of exp 7/8b, so there is no k cliff.

**Also measured, same machinery:** the truly spatial *directly-above* reference (parity-remapped) has
≈zero per-strip value on this suite — its per-strip best-of under the mixture model is ratio-neutral
(wood +7.6% all-top; the decision only ever flips a handful of strips, e.g. wall2 −0.18%). The
zigzag-column reference is the one that carries the gain.

**Kept:** this is the **new baseline** (1.4323). Stream format: 8 extra header bytes after the strip
seed, nothing else. Decoder: flagged strips decode row-parallel (no serial zigzag chain) — the exp 9
GPU motivation, now paid for only on the strips that benefit. Regression test: `strip_predictor`
(two synthetic patterns that force the all-ones and the all-zeros flag words, byte-exact round-trip).

---

## 12. YCoCg-R color encoding

**Idea (yours):** encode the endpoint colors in reversible YCoCg-R —
`Co = R−B; tmp = B + Co/2; Cg = G − tmp; Y = tmp + Cg/2` (inverse: `tmp = Y − Cg/2; B = tmp − Co/2;`
`G = Cg + tmp; R = B + Co`) — and delta the YCoCg components against the reference block, since the
transform "already" decorrelates green from red/blue, making the current explicit decorrelation
(`ΔR − ΔG/2`, `ΔB − ΔG/2`) redundant.

**Why the premise is wrong for 565:** YCoCg-R is the decorrelated basis for *equal-depth* channels.
In 565, green has twice the precision of red/blue, so a pure luminance step is
`(ΔR, ΔG, ΔB) = (x, 2x, x)`, and:
- current scheme: `(ΔG, ΔR − ΔG/2, ΔB − ΔG/2) = (2x, 0, 0)` — luminance in **one** 6-bit component
- YCoCg-R: `(Y, Co, Cg) = (1.5x, 0, x)` — luminance in **two** components: `Cg = ΔG − (ΔR+ΔB)/2 =
  2x − x = x ≠ 0`, and `Y` carries 1.5x on top. The "green↔blue/red" correlation is only removed in
  the 8-8-8 sense; on the 565 grid the 5-bit channels move at half green's rate, so `G − (R+B)/2` does
  **not** collapse under a brightness change. The current ΔG/2 decorrelation is precisely YCoCg-R with
  the one depth correction the 565 grid needs; standard YCoCg-R undoes it.

**Method:** offline cost study (exp 5 style, no code change): real stb_image → stb_dxt(HIGHQUAL) →
packed BC1 on the 74-image suite, real `le_static_model_init` models, exact Rice bit cost per symbol,
4-byte strip alignment and the full header mirrored. A replica of the shipped scheme (v0) reproduced
the real `bcp_compress_bc1` stream **byte-exact on 74/74 images** (200k fuzz round-trips of both
transforms, 0 decode mismatches, 0 out-of-alphabet symbols). Three variants measured, each with its
best-case per-strip predictor flag:

| variant | symbols | avg ratio | wins/74 | worst | colors payload |
|---|---|---|---|---|---|
| baseline (current) | (ΔG, ΔR−ΔG/2, ΔB−ΔG/2), 7-bit | **1.5784** / 1.5201 bw | — | — | 4182 KB |
| ycocg_abs (the literal proposal) | (Y, Co, Cg) of the color, deltaed, 8/7/8-bit | 1.5298 / 1.4692 bw (−3.17%) | **0** | −7.95% (drygrass) | +12.0% |
| ycocg_dlt | YCoCg of the delta, 8/7/8-bit | 1.5421 / 1.4806 bw (−2.39%) | 3 (≤ +0.40%) | −7.45% | +9.3% |
| ycocg_565 (depth-correct: upscale R,B to the 6-bit grid first) | (Y, Co, Cg), 8/8/8-bit | 1.5449 / 1.4869 bw (−2.15%) | **0** | −4.84% | +7.8% |

(baseline measured on the current code: 1.5784 avg / 1.5201 byte-weighted; the 1.4323 logged at the
top of this file predates later code/suite changes — the A/B comparison is same-code, same-suite.)

**Why it lost:** the luminance leak above. Two of the three YCoCg components carry the same luminance
signal, and the independent 1-D static Rice models cannot exploit their correlation — luminance-
dominant content (i.e. all of it) pays for it, worst on high-frequency grass (−8%). Even the
depth-correct 565-upscaled form — which for a luminance step emits exactly the same `(2x, 0, 0)`
structure as the current scheme — still loses on 74/74: for chroma it is a rotation of the same
information to a *wider* integer scale (`Co = 2(ΔR−ΔB)` is 2× wider than the current chroma symbols,
and the 8-bit symbols widen the rank tables). The 3 ycocg_dlt wins (Wood_03, wall3, rustywall3, all
≤ +0.40%) are within the predictor-flag re-selection noise. Note also that adopting any variant is a
stream format change (7→8-bit color symbols, 128→256 rank alphabets) requiring a GPU decoder update —
a cost the loss already rules out.

**Outcome:** not adopted. The current `(ΔG, ΔR − ΔG/2, ΔB − ΔG/2)` basis stands: it is YCoCg-R done
for 565, and its equal-depth cousin loses by 2-3% on this suite. Do not re-litigate.

---

## 13. Spatially-smooth VQ codebook + zigzag reference delta (the open thread)

**Idea (the open thread, now measured):** the reference is the largest byte component and stays
near-8-bit incompressible because it is a VQ code index that is not spatially coherent, and neither
codebook reordering nor delta-coding moves it (exp. 2/4/5). The lever that *would* is a **better VQ
codebook** — more/smarter centroids, or spatially-aware quantization — so the index surface is
inherently smoother and the residual smaller. Two halves:

1. **Spatially-aware codebook order:** search the permutation of the 256 table slots that minimizes
   the expected zigzag adjacency of the reference bitmaps — greedy construction plus steepest-ascent
   swap local search on Σ W·|posdiff| (W = joint block-pair frequency) — then zigzag-delta the
   reference under that order. This is the *maximum* smoothness any ordering of the current centroids
   can buy: if best-order + delta does not beat raw, no ordering can.
2. **Smarter centroids (the residual half):** covered by the already-measured exp. 7 (stage 2) and
   10 ablations of the `vq_top_table` refinement (see below).

**Method:** faithful offline cost study (exp. 5/12 style, no code change). The scratch tool
`#include "bc_packed.c"` and mirrors the unit-test pipeline exactly (stb_image → stb_dxt
HIGHQUAL → `extract_4x4_rgba_block` at pixel coords `x*4, y*4` → `build_top_table` → `nearest32`
selection), then prices the reference component with the real `le_static_model_init` models. The
replica reproduces the unit test byte-exact (metal.png 1.405311, stream 373,076 B, table 256) and
its simple-average baseline 1.4341 matches the current suite stats (the 1.4323 logged at the top of
this file predates the later suite changes, cf. exp. 12's note) before any number is trusted.

**Result:** 74-image suite. The reference under candidate codebooks/orders (bits/block):

| reference encoding | bits/block |
|---|---|
| raw (current) | 7.778 |
| zigzag-delta, no reorder | 8.353 |
| zigzag-delta + best spatial reorder | 8.107 |

**Transition census** of the reference map over all adjacent zigzag block pairs: **85.7%** of
transitions are between *genuinely different* centroids (> 8-bit Hamming in the 32-bit index);
only **2.4%** are the same centroid and **2.8%** are brittle flips (≤ 4 bits).

Per-image new ratio (delta + best reorder replaces the raw reference; all other components
identical): **1 improved** (Wood_16 +0.24%), **73 regressed** (all > 0.5%; worst Wood_03
−2.88%). Simple average **1.4341 → 1.4239 (−0.72%)**, byte-weighted 1.3830 → 1.3732. Suite-wide
reference payload 2,755,618 → 2,872,383 B (**+4.24%** on the 16.8%-of-stream component ≈ −0.7%
overall).

**Why it lost:** the index surface is **inherently wide**, so the lever's premise fails at its root.
Adjacent DXT 4×4 blocks mostly have genuinely different index bitmaps — 85.7% of neighbor pairs jump
between centroids that differ in more than 8 of 16 texel indices. The incoherence exp. 2/4/5 measured
is **content, not codebook**: no permutation of the table can co-locate centroids that the content
genuinely jumps between, so even the *best* reorder + delta (8.107) sits +0.33 bits/block **above**
raw (7.778) — the same sign and magnitude class as exp. 2's un-reordered delta, and the 2.8% brittle
flips are the only part a smarter codebook could smooth (≈3% of the surface). The smarter-centroid
half is likewise closed by the measurements exp. 13 was supposed to refine: exp. 7 (stage 2) and
10 showed the VQ majority-vote centroids are *strictly closer* than the exact patterns to the
non-exact blocks (avg nearest popcount 5.36 refined vs 5.59 exact) — a bitwise majority vote over
the sample *is* the Hamming-optimal centroid for each cluster, so "smarter centroids" cannot beat
it, and the residual is at the Hamming limit of a 256-entry table for this content.

The one untested variant is a **spatially adaptive codebook** (multiple per-region tables, format
v2): it would let *different* regions use different centroid sets, but the same 85.7% wall applies
*within* each region's surface, and it adds per-block table-ID overhead plus the GPU decoder rework
exp. 12 flagged for any format change. Not pursued.

**Caution (measurement):** the first cut of this study ran on a 4× horizontally *shifted* RGBA
extraction (the scratch tool passed the block's column `x` where the test passes the pixel coord
`x*4`), which scrambled the generated BC1 and produced a phantom 1.5784 "baseline" that looked like
a win. The faithful replica (pixel coords, the test's flat-buffer layout) reproduces the unit test
exactly. Any future study of this pipeline must mirror the test's pixel extraction or it measures a
different encoder.

**Kept:** the closed verdict on the open thread. Both halves of "better VQ codebook" are measured
dead ends for this content class: reordering + delta cannot harvest smoothness the content does not
have (85.7% real transitions), and the majority-vote centroid is already the Hamming-optimal
256-entry codebook (exp. 7/10). The reference component is incompressible as a VQ index; the only
remaining structural lever is the format-v2 per-region table, gated behind the same wall.

**Outcome:** not adopted; no code change. The repo stays at the 1.43 baseline (13/13 tests pass).
This resolves the first lead of the open thread below.

---

## 14. Sub-byte index-residual structure

**Idea:** `difference` is the whale (~40% of the payload) and currently pays **one full byte per
differing byte**, but the differing bits are sparse (1.90 differing bits per set byte on the
suite): maybe sub-byte structures price cheaper. Four variants, all still 8-bit-model-friendly
(format-v2 candidates of the exp 16 class, each re-fitting its own best `k` and rank tables):
- **v1 nibble split:** each differing byte as low/high nibbles (two 16-symbol models).
- **v2 per-texel:** a 256-symbol mask of *which texels'* 2-bit indices differ, + the 4-symbol
  values of the differing texels.
- **v3 no mask:** 16 models with one 4-symbol value per texel (all 16 texels, no mask at all).
- **v4 nibble mask:** a 4-symbol mask of which nibbles of each byte differ + 16-symbol nibble values.

**Method:** offline cost study (exp 5/12 style, no code change): the shipped pipeline (stb → DXT
HIGHQUAL → `build_top_table` → `nearest32`), the residual component repriced per variant.

**Result:** 74-image suite, v0 = the shipped 4-bit byte mask + one 8-bit model per differing byte:

| variant | index-residual payload | Δ |
|---|---|---|
| v0 shipped | 6405.1 KB | — |
| v1 nibble split | 6553.7 KB | **+2.32%** |
| v2 texel mask + values | 6793.4 KB | **+6.06%** |
| v3 16 × 2-bit texel values, no mask | 8331.7 KB | **+29.9%** |
| v4 nibble mask + values | 6591.3 KB | **+2.91%** |

**0/74 images win on any variant.**

**Why it lost:** the shipped byte residual is already essentially at its entropy floor (the
entropy-floor study measured the difference-byte model at 103% of its entropy), and every split
pays for itself: a sub-byte symbol that *is* set is less concentrated near zero than the whole
byte (a sparse byte like `0x0F` prices ~1+q at k=4 in one symbol, but its low nibble `0xF` is a
mid-range value of a flatter 16-symbol distribution, and the split adds a second symbol plus a
second rank table). Per-texel is the same argument with a 256-symbol near-uniform mask on top.
The byte mask + per-byte model *is* the structure; below it there is nothing left.

**Kept:** nothing. The 16-symbol mask + 8-bit byte model stays.

---

## 15. Full-assignment Lloyd rounds in the VQ refinement (the keep)

**Idea (measured follow-up of the exp 13 closed "smarter centroids" lead):** the shipped
`vq_top_table` runs 4 Lloyd rounds of which only the first is a full assignment; rounds 2–4 are
jittered-sampled (steps 5/11/17 with the error-feedback bucket). A majority vote taken over 1/step
of the blocks is a *sampled* majority: centroids of moderately populated clusters stop moving
before they reach the Hamming optimum of the **full** population. Append **two full-assignment
Lloyd rounds** (step 1, all blocks) after the four adaptive rounds — the same `vq_refine_round`
body, same bitwise-majority update, same final `count > 1` filter — so the centroids converge on
every block. No format, decoder, or model change; the `vq_refine_round` helper is the only new
abstraction.

**Method:** offline cost study on the 74-image suite first (exp 5/12 style: byte-exact pipeline
replica, reference + mask + difference repriced under the shipped 8-bit models), round-count and
ordering sweep, then implemented and re-measured on the real stream.

Study (index payload, 74-image suite):

| variant | byte-weighted | mean per image | profile |
|---|---|---|---|
| shipped (1 full + 3 sampled rounds) | — | — | — |
| vq + 2 full (**the ship**) | **−0.16%** | −0.31% | 71 improved, 3 flat, 0 regressed; best Wood_04 −2.21% |
| vq + 3 full | −0.17% | −0.04% | — |
| vq + 6 full | −0.18% | −0.30% | the knee is at 2, more rounds buy ≈ nothing |
| 6 full, then vq (full rounds first) | −0.03% | 0.00% | order matters: the jitter must come first |
| pure full (4/6/8 rounds, jitter removed) | +0.58% | +0.87% | the jittered sampling *explores* a better local optimum — keep it |

**Result (implemented, 74-image suite, 14/14 tests pass, deterministic streams):**
- average ratio **1.4341 → 1.4363 (+0.15%)**, byte-weighted 1.3830 → 1.3840 (+0.08%);
  **55 improved, 6 flat, 13 regressed** (best Wood_04 +2.17%, worst Wood_13 −0.33%).
- components: difference 6590730 → 6546166 B (**−0.68%**), reference 2755657 → 2774947 B
  (+0.70%), mask 1181235 → 1185116 B (+0.33%), colors untouched (up to −13% difference on the
  wood-plank scans — the study's per-image profile, reproduced on the real stream).
- top table: a full final round assigns every block, so (nearly) every centroid holds ≥ 2 blocks
  and the `count > 1` filter stops pruning: total table size 17170 → 18940 entries across the
  suite (+1770 B of stream header — the whole story of the 13 regressions, all in the 512² class
  where that header is a bigger share of a smaller stream, and where the reference `k` cliff of
  5→6 on some images compounds it).
- decompression throughput unchanged (the decode path is untouched); the compressor pays two extra
  full `nearest32` passes, which the README's "compression can be slower" clause covers.
- regression test `top_table_full_refine`: a rare exact pattern (2 of 256 blocks, 4 bits off the
  common one) must survive — the old sampled final round never visits its blocks and dropped the
  entry (verified: old code returns a 1-entry table on that image), the full rounds keep it (2).

**Why it wins:** the sampled majority vote is a biased estimator — over 1/17 of the population a
bit-flip vote has enough noise to leave centroids short of the population's Hamming optimum, and
the `count > 1` filter then pruned exactly those weakly-sampled centroids. The full rounds finish
the job: the difference component drops suite-wide (the study's −0.16% on the index payload, of
which difference is the whole swing), and the centroid refinement is what the exp 7/10 ablations
already proved *closer* than the exact patterns to every non-exact block.

**Why the study said 0 regressions and the real stream has 13:** the study prices only the three
index components; the real stream also carries the top-table header, which grows as the filter
stops pruning, plus the standing reference k-cliff cost of exp 7/8b (moving centroids re-shapes
the reference distribution; on a few 512² images the fitted `k` flips 5→6 and costs ~1 bit on a
near-uniform 8-bit symbol, more than the difference gain there). The study is a *predictor*;
the real stream is the verdict (cf. exp 13's caution, and the same lesson as exp 8b).

**Kept:** this is the **new baseline** (1.4363 / 1.3840). Stream format, decoder, and
`bcp_stats` are unchanged.

---

## 16. 512-entry top table (9-bit reference, format v2)

**Idea:** double the table to 512 entries (top-512 exact patterns + the exp 15 full-assignment
Lloyd recipe) so more, closer centroids shrink the residual; the reference becomes a 9-bit
raw-Rice symbol (`LE_ALPHABET_SIZE = 256` caps the rank models, so a 512-symbol reference must
leave the rank coding — exp 5's constraint; a format-v2 candidate).

**Method:** offline study on a copy of `bc_packed.c` with `TOP_TABLE_SIZE = 512` (all internals
scale; `vq_top_table`/`nearest32` byte-identical to the repo's, verified by diff), 74-image
suite, reference repriced as 9-bit raw Rice with its own best `k`, everything else shipped.

**Result:** suite totals on the index payload: **difference −6.86%** (the extra centroids are
closer, ≈ −4.3% of the index payload) but reference + mask + the doubled table header net to
**+1.41%** (10256.4 → 10400.5 KB, ≈ +0.9% stream). **2/74 images win** (Wood_03 −3.20%,
Wood_04 −4.48% — exactly the images exp 15 improved most), worst +3.43% (woodplanks2).

**Why it lost:** the same mechanism exp 7's stage 2 and exp 10 measured, scaled: the extra 256
slots are filled with *rare* patterns (counts below the 256th most frequent), so the reference
distribution flattens across 512 values — a near-uniform 512-symbol raw-Rice symbol costs ~1 bit
more than the 256-symbol one (cf. exp 5) — and the table header doubles on a per-image basis that
hurts the 512² class most. The −6.86% difference gain is outweighed roughly 2:1. Combined with
exp 7/10/13, the codebook-size frontier is closed: *more* centroids trade a small residual gain
for a flatter reference + a bigger header, *smarter* centroids are already Hamming-optimal (exp
13) and the exp 15 full rounds already take them. The only structural lever left is contextual
(joint) coding, i.e. format v2 — see the open thread.

**Kept:** nothing. The 256-entry table stays.

---

## 17. Per-row color predictor (the open-thread lead)

**Idea (the second open-thread lead, the per-row refinement of exp 9/11):** subdivide the
per-strip color-predictor choice of exp 11 per scanline: one flag bit per row (`64 × strip_width`
bits: 16–32 B on the suite, vs the 8-byte per-strip word), decided by the same
`color_delta_energy` rule applied per row, so the static models fit the emitted distribution
exactly (no k cliff, the exp 7/8b standing lesson).

**Method:** offline cost study (exp 12 style, no code change): the 6 color models fitted and
repriced under the shipped per-strip flags and under per-row flags, 74-image suite, including the
flag-header and rank-table bytes (the study charges one byte per row flag, the worst case — packed
1-bit flags would cost 8× less).

**Result:** the per-row re-decision produces the **same color symbols** as per-strip on every
image — the six models' rank-table headers are byte-identical under both flag schemes (the set of
emitted symbols does not change) and the colors payload matches to 0.1 KB on every image: the
strip-level energy rule and the row-level one agree on essentially every row, because the strip
decision averages 4–16 rows of the same texture and row-level noise does not flip the aggregate
winner. The only real difference is the flag word. Per-image delta (payload + flags + rank
headers): **+0.16% (grass) to +0.70% (kodim09) — 0/74 win**, the worst exactly where the flag
word is biggest relative to the stream. Even at packed 1-bit flags the payload gain is zero, so
the flags can only cost.

**Kept:** nothing. The per-strip predictor of exp 11 stays, and it is now measured **optimal**
at its own grain: the decision is invariant to subdividing the strip. Do not re-litigate.

---

## 18. Per-model raw-byte `q_escape` (the keep)

**Idea:** the static models' rice escape used a *fixed per-k* table shared by all nine models
(the decoder's 64-bit reservoir refills only below 32 bits, so no threshold above ~16 was ever
legal, and the table's high-k entries were 255 = no escape). An escape threshold is only useful
where it sits at the *knee* of the histogram: too low and ranks that would have fit rice pay
the Q + 9-bit raw-byte escape, too high and the tail pays q + 1 + k bits unbounded. The nine
models have very different shapes (peaked color deltas, near-uniform references, 16-symbol
masks), so one table per k mis-prices most of them. Give each static model its own `q_escape`
in the stream and search (k, q_escape) jointly against the histogram: the ranks are bucketed by
q = rank >> k and every legal Q is scored in one pass (suffix/prefix sums of the buckets), the
pair minimizing the exact bit count wins, and the legal range stays under the 32-bit invariant
(Q ≤ 31, q + 1 + k ≤ 32). When a histogram has no heavy tail the optimum is Q = max_q + 1 —
beyond the largest rank that occurs — and the escape never fires, so peaked models lose nothing.
The dynamic models keep the fixed table.

**Result:** 74-image suite, 14/14 round-trip, deterministic streams:
- average ratio **1.4363 → 1.4438 (+0.52%)**, byte-weighted 1.3840 → 1.3900 (+0.43%);
  **74/74 improved, 0 regressed, 0 flat** (best kodim24 +1.42%, kodim07 +1.27%, Wood_08
  +1.26%; worst wall3 +0.01% — even the smallest win clears the +9 B of model headers).
- components: colors 5,728,137 → 5,660,105 B (**−1.19%**, the whole story), difference
  6,546,166 → 6,543,442 B (−0.04%); reference and mask are byte-identical (their q's stay
  below the fitted no-escape boundary, so neither the escape nor the k moves).
- the joint search re-picks `k` where the fixed table had mis-priced the escape — the exp 7
  k-cliff, now working *in the models' favor*: green0 3→2 on 14 images, green1 3→2 on 14,
  plus smaller 1→2 / 4→3 flips (green0 20/74, green1 24/74, blue 4/74, difference 6/74 — all
  downward). Example: kodim07 green0 (39 symbols, k = 0) fits Q 16 → 31: ranks 16..30 drop
  from the 25-bit escape to 17..31 rice bits, only the 8 tail ranks pay the 40-bit escape.

**Kept:** this is the **new baseline** (1.4438 / 1.3900). Stream format: the model header grows
2 → 3 bytes (count − 1, k, q_escape), the rank table starts at offset 3 (max model size 258 →
259 B) — the one change the GPU decoder must adopt: use the per-model `q_escape` on the static
decode path. Decoder throughput is unchanged (the static decode path is byte-identical in shape,
only the threshold differs). The round-trip suite covers it: the escape path is exercised by the
peaked color models on the image suite, and the `synthetic_tests` header helpers parse the new
layout.

---

## 19. Contextual color models: a green-delta context on red/blue (format v2)

**Idea (the open thread, implemented):** the six independent static color models structurally
cannot price the *joint* correlation between the per-block color symbols (cf. the entropy-floor
study behind the open thread: colors 117% of its floor, the largest slice of the remaining
≈6.7% of total headroom). Give the color symbols a *context* — a coarse bucket of a green
delta that is already known when the symbol is decoded — so each block is priced by a model
fitted to its own regime instead of the image-wide mixture. Final design (after two iterations,
see below): **context on red and blue only**, three value buckets of the 6-bit green delta
(negative / zero / positive), one shared `color_delta_context` used identically by the
histogram, compress, and decompress passes:

- `red[0], blue[0] | bucket(this block's ΔG0)` and `red[1], blue[1] | bucket(this block's ΔG1)`
  — chroma scale coupling: the decorrelation (exp 12's ΔG/2) removes the *linear* luminance
  component, the residual chroma still scales with the local luminance energy
- `green[0], green[1]` — **uncontexted** (the auto-correlation and the DXT1-bracket contexts
  were dropped, see the iteration record)

Every symbol stays in the stream exactly once, in the same order; the context is derived from
the block's own just-decoded green delta — no state crosses blocks or endpoints, and the
selection costs zero payload bits. Stream format v2: the model header grows 9 → 17 models
(14 color + reference/mask/difference unchanged), no other framing change. `bcp_stats`
reports the zero-context (middle bucket) `k` for red/blue. Regression test `color_context`:
a quadratic green ramp (delta 2i+1 mod 64) sweeps the negative/positive buckets on both
endpoints, byte-exact round-trip; the `synthetic_tests` header helpers walk the 17 models.

**Iteration record:**
- *First cut: context on all six symbols, 5 buckets* (`≤ −8, −7..−1, 0, 1..7, ≥ 8`; green[0] on
  the previous block's ΔG0, green[1] on the current ΔG0, red/blue on their own): 1.4438 →
  **1.4694 (+1.77%)**, 74/74 improved, colors −4.82% — but CPU decompression 3065 → ≈2430
  MiB/s (**−15…−21%**): six data-dependent model selections per block, 30 live tables.
- *Final (in the tree): red/blue only, 3 buckets.* The user dropped the green contexts ("no
  proven link that green1 and green0 are related") and halved the bucket count. Result below;
  the combined drop costs +0.76% of the size gain but recovers nearly all of the speed.

**Result (final: red/blue only, 3 buckets):** 74-image suite, 15/15 tests, deterministic
streams, vs the 1.4438 baseline:
- average ratio **1.4438 → 1.4583 (+1.01%)**, byte-weighted 1.4029 → 1.4151 (+0.87%), total
  stream 16,313,392 → 16,180,692 B (**−0.81%**); **74/74 improved, 0 regressed, 0 flat**
  (worst kodim13 +0.19%; best Wood_02 +3.50%). 512² class +1.16%, 1024² class +0.74% — the
  per-image gain beats the +8 rank tables even on the smallest streams.
- components: colors 5,660,105 → 5,520,014 B (**−2.48%**, the whole story); reference, mask,
  difference byte-identical (untouched). The 5-bucket first cut reached −4.82%; the drop to
  red/blue-only + 3 buckets gives back half of it (the green contexts carried ≈ half the gain
  and most of the speed cost).
- CPU decompression (ground.png 1024², 18 threads, means of repeated runs): 0.163 s →
  0.167–0.171 s, **≈3065 → ≈2970 MiB/s (−0…−3.5%, inside the baseline's own run-to-run
  noise)** — the decode loop pays 4 data-dependent selections per block against 14 live
  tables (vs 6 / 30 for the 5-bucket cut); the green symbols decode on the fixed-address
  baseline path. Compression is a bit slower (8 extra histogram arrays + 8 model fits) —
  covered by the README's "compression is expected to be a lot slower" clause.

**Why it wins (the mechanism, measured):** one image-wide model prices every block at the
*marginal* distribution; per-context models price each block at its *conditional*
distribution, H(X|ctx) = H(X) − I(X;ctx). The selection is free (decoded state), so the gain is
pure mutual information minus ≈8 rank tables of header. It is the same mechanism as the
shipped per-endpoint split (3 → 6 models) with a *content-derived* key instead of a positional
one — and unlike exp 6/8b the context is genuinely predictive, so 74/74 improve.

**Kept (shipped, nothing reverted):** the trade was almost pure win on the CPU yardstick: +1.0%
size, 74/74 improved, decompression neutral. The GPU kernels adopted the context selection and
the model header. New baseline 1.4583 / 1.4151, stream format v2. A second-level context on
endpoint 1's green delta (the sign of endpoint 0's) was added on top — the shipped design the
README describes. The leftover size vs the 5-bucket cut (≈0.76%) is the price of dropping the
green contexts and halving the buckets; the remaining tuning knobs are the bucket boundaries
(3 is a first guess) and, if the size ever needs to come back, re-adding a green context
measured per symbol.

---

## 20. Color-pair sliding dictionary (format v3)

**Idea (user-requested):** endpoint colors repeat on many textures, so instead of always deltaing
both endpoints against the color predictor, keep a sliding dictionary of the last 256 endpoint-color
*pairs* of the strip's zigzag chain (a 32-bit entry = the two 565 colors packed, one ring buffer per
strip, `color_dict`). Before each block's deltas, write one flag bit:
- 1 + a reference (the distance to the most recent exact match, minus one, in
  `ceil(log2(min(position, 256)))` bits — 0 bits for the first block, 8 bits once the window is full;
  "be smart with bits": the 4th block references at most 3 back → 2 bits) → skip the six color-delta
  symbols. The decoder reads the flag, and on 1 reads the reference and copies the two colors of the
  referenced, already-decoded block.
- 0 → the six color-delta symbols as before.

The match is decided on the *decoded* colors only, so it is identical on the compressor and the
decompressor and independent of the color predictor (a matched block still emits its indices). The
color models are fit on the deltas of the *non-matched* blocks (the histogram skips matched blocks),
the ones actually emitted. Mirrored in the CPU decoder and the Metal kernel (a 256-entry `dict[256]`
thread-local ring; the decoder only *reads* the referenced slot, never scans, so it stays cheap).

**Result of the forced version (match on any exact hit, 74-image suite, 16/16 tests incl. the CPU + GPU
round-trip):** average ratio **1.4587 → 1.4552 (−0.24%)**; byte-weighted **1.4020 → 1.3945 (−0.53%)**;
**25 improved / 44 regressed / 5 flat**. Structured content **wins** (wall2 +2.95%, Wood_04 +2.59%,
Wood_03 +2.27%, rustywall3 +2.06%, wall3 +1.46%, woodplanks2 +1.36%); feature-rich content **loses**
(grass −1.73%, drygrass −1.74%, sand −1.80%, rock02/04 −1.82%, sky −1.53%, bricks −1.44%) — colors
are mostly *unique*, so almost no block matches and the unavoidable 1-bit-per-block flag dominates. The
win is real but concentrated in a minority of structured textures; the price is paid on *every* block of
*every* image, which made the forced version a net loss.

**Refinement 1, implemented (user-approved): the per-strip enable flag.** One bit per strip in the stream
header (8 bytes, after the predictor word): a strip pays one flag bit per block when enabled, so it is
enabled exactly when the total savings of its matched blocks — the six color deltas they would emit
(priced with `le_symbol_cost` on the provisional models) minus the reference they pay — exceed the
per-block flag cost (`savings > num_blocks`, tie → disabled). Disabled strips write exactly the six
color-delta symbols with no flag: **byte-identical to the dictionary-less format, zero overhead**.

This requires a two-pass model fit (losslessness: the color models' rank tables must contain every
symbol the encoder emits, and a disabled strip emits *all* its deltas while an enabled strip emits only
the non-matched ones): the provisional models (fit on every block's deltas) price the per-strip
decision, then the final color models are refit on the deltas that are actually emitted — every block
of the disabled strips, the non-matched blocks of the enabled ones. The decision is a one-time
approximation (it prices deltas with the provisional models) but is stored in the header and read back
by encoder and decoder alike, so the stream stays lossless. Compression cost: two extra block walks in
`init_static_models` (provisional histogram, decision); the index histogram and the VQ nearest search
are unchanged.

**Final result (74-image suite, 18/18 tests pass incl. the CPU + GPU round-trip):**
- average ratio **1.4587 → 1.4654 (+0.46%)**; byte-weighted **1.4020 → 1.4073 (+0.38%)**.
- **44 improved / 5 regressed / 25 flat** — the flat images are byte-identical to the baseline (every
  strip disabled), the 44-image regression of the forced version is closed. Best +2.95% (wall2),
  Wood_04 +2.57%, Wood_03 +2.26%, rustywall3 +2.05%; worst −0.14% (kodim15), the rest of the 5
  regressions ≤ 0.02% (the 8-byte header on near break-even strips).
- CPU decompression neutral (ground.png benchmark, inside run-to-run noise); the GPU kernel keeps the
  256-entry thread-local ring and only skips the flag read on disabled strips, so GPU throughput is
  unchanged.

Regression tests: `color_dict_repeat` (all strips enabled, period-8 colors, variable-width reference)
and `color_dict_per_strip` (top half periodic → the 32 low enable bits set, bottom half all-distinct
→ the 32 high bits clear; pins the enable word, the 1-bit/6-delta payload floor, and the round-trip).
The `stats_constant_image` colors floor is the 1-bit flag per block: it holds for either per-strip
decision (a disabled strip's six deltas are six symbols of ≥ 1 bit each).

**Kept — this is the new baseline.** Remaining refinement (not implemented, small expected value):
*cost-aware match* — emit the reference only when `1 + ref_bits < ` the six deltas' actual bit cost,
otherwise emit the six deltas; it would trim the few remaining cases where a match is more expensive
than the deltas inside an enabled strip.

---

## 22. 8 x 8 tiles (BC1, BC4, BC5; BC3 inherits)

**Idea:** the 64 decompression streams were full-width strips (each spanned the whole image width).
Rearrange the block grid into an even 8 x 8 tile layout instead: stream `s` becomes tile
`(tx, ty) = (s % gx, s / gx)` with bounds from a single helper shared by every block walk,

```text
x0 = tx * width_blocks / gx    x1 = (tx + 1) * width_blocks / gx
y0 = ty * height_blocks / gy   y1 = (ty + 1) * height_blocks / gy
```

`gx` is 8 / 4 / 2 / 1 for `width_blocks` of 32+ / 16+ / 8+ / less and `gy = 64 / gx` (both derived from the
width alone, so the stream header, `num_strips` = 64, and the C API are unchanged). The tile-local walk is
the same zigzag rows / `position` / row-above predictor / seed as the strip walk, just confined to the tile.
The even split also covers images whose block count is **not** a multiple of the tile size: the old
full-width truncation silently dropped the trailing block rows of such images, the even split keeps them.

**Result (74-image BC1 suite, all tests pass incl. the CPU + GPU round-trip):**
- BC1 average ratio **1.4676 → 1.4905 (+1.6%)**, matching the offline study's 8 x 8 estimate (1.4910).
- BC4 **1.1342 → 1.1351** and BC5 **1.0995 → 1.0985** — neutral: the 1024² maps already had 4+ block rows per
  strip, so the grid shape alone barely moves them. Their real gain comes from exp. 23.
- BC3 **2.8199 → 2.8787 (+2.1%)**: the color half is BC1 (which gains), the alpha half is BC4 (neutral), so BC3
  inherits the BC1 win through the color half.
- CPU decompression (ground.png bench) inside run-to-run noise; the GPU kernel keeps the same 64-thread dispatch
  and only the per-tile bounds change, so GPU throughput is unchanged.

**Kept — this is the new baseline.** This is a **breaking stream-format change**: the same header now implies a
tile layout rather than a full-width strip layout, so a stream written by an older (strip) compressor will not
decode with this one (and vice versa). No API / header-byte change. Regression tests: `tile_uniform_colors`
(per-tile seeding + state reset), `tile_column_predictor` (row-above predictor inside a tile), `odd_dimensions`
(36 x 70 blocks — the dropped-trailing-rows fix). The layout-dependent tests `strip_uniform_colors` /
`row_varying_colors` / `periodic_color_pairs` now exercise per-tile variants of their patterns and still pass
unmodified.

---

## 23. Cross-block index context for BC4 / BC5 (the 8 x 8 [left][top] neighbor mapping)

**Idea (exp 22 follow-up):** the BC4 / BC5 index models are a set of 64 static 8-symbol
Rice models, one per entry of the 8 x 8 [left][top] context matrix (the 3-bit indices of the
two decoded neighbor pixels of the texel). For the 8 texels on a block's top / left edge those
neighbors live in *other* blocks (the block above, and the chain-previous block for column 0),
whose 3-bit indices the matrix never sees — only the decoded 8-bit texel *values* are available.
Map each edge texel's neighbor value to the nearest entry of the current block's BC4 palette
(the 8-value / 6-value mode expansion of the two endpoints, the standard D3D rule) and use that
pseudo-index as the context, so all 16 texels of every block price the 8 x 8 models instead of
8 of the 16 falling into the degenerate 0-neighbor context. BC3 inherits the change through
its BC4 alpha half. No header byte, no API change; encoder, CPU decoder, and Metal kernel must
agree on the mapping.

**Method:** one shared helper computes the 8 edge pseudo-indices per block / channel: the 4 top
texels take their neighbor from the block above (row 3 of the block, raster indices 12..15),
the 4 left texels from the chain-previous block (the zigzag predecessor, the edge column facing
this block: column 3 on even rows, column 0 on odd rows — the zigzag is continuous across the
row boundary, and both the encoder and the decoder use the chain-previous because it is the only
same-row block both have seen, which keeps the per-tile-parallel decode dependency-free). The
palette expansion is the exact hardware formula (613566757 = (2^32+3)/7 makes the multiply-shift
exact for every palette value); the neighbor-to-index map is an 8-way argmin over the palette,
ties to the lower index. All three index passes (histogram, compress, decompress) code the full
16 indices under the 8 x 8 models with the 8 edge texels using the mapped pseudo-indices.

**Result (red_brick 1024x1024, 4-image bc4/bc5 suites, M2 Max CPU, 3-run means, GPU round-trip
byte-identical to CPU):**

| metric | baseline (exp 22) | v1 full mapping | v2 division-free mapping |
|---|---|---|---|
| BC4 avg ratio | 1.1351 | 1.1440 (**+0.8%**) | 1.1440 (identical streams) |
| BC5 avg ratio | 1.0985 | 1.0963 (**−0.2%**) | 1.0963 (identical streams) |
| BC4 CPU decompression | 484 MiB/s | 293 MiB/s (**−40%**) | 317 MiB/s (**−35%**) |
| BC5 CPU decompression | 557 MiB/s | 285 MiB/s (**−49%**) | 310 MiB/s (**−44%**) |

**Why it lost:** the gain axis does not clear the bar and the cost axis fails it decisively:
- **Ratio:** BC4 +0.8% is a marginal win, but BC5 *loses* 0.2% (the red channel of a normal map
  is near-uniform-random 3-bit indices; the 6-value / degenerate palettes of flat regions map the
  neighbor values into a few entries, and the 8 x 8 models — now 100% contextual — get a flatter
  distribution with the same 64 model headers). Averaged over the two formats, the size is a wash.
- **Speed:** the plan's gate allows BC4 −10% and BC5 −5%; the measured −35…−44% (v2) is 3.5-8.8x
  over. The per-block cost is 2 neighbor index unpacks + 3 palette expansions + 8 neighbor
  mappings per channel block, on top of a decode loop of 16 serial model decodes per block —
  there is no headroom. The division-free mapping (v2, byte-identical streams: the nearest-search
  argmin is invariant to the division→multiply-shift reformulation) recovers only the divisions
  (v1→v2: BC4 293→317 MiB/s). The plan's prescribed fully-arithmetic mapping (v3: one reciprocal
  per block, one multiply + shift per texel, no 8-way search) was not implemented — it cannot
  clear the gate: its per-block *fixed* cost (the neighbor reads and the 3 palette builds) is
  identical to v2's, so it can recover at most the search cost, a smaller slice than the divisions
  v2 already removed, landing well short of the 435 MiB/s (BC4) the gate requires.

**Kept:** the mapping is now proven not worth its decode cost on this suite — do not re-litigate
the full 16-texel contextualization. If a variant is ever revisited, the cost must move to a
per-row or per-tile granularity (e.g. only the 4 left-edge texels, which need no read of the
block above) or the neighbor map must collapse to a 2-bit quantile instead of an 8-way search;
both are unmeasured, and the BC5 negative above is the stronger argument against the lever.

---

## 24. Stream-format validation from the plan's "16 color models" (the 18-model correction)

**Idea:** the header-compression plan describes the BC1 stream as "16 color models ... 19 models
total", and its H1 validation requires the top-table byte *multiset* to be identical between the
baseline and new streams (only the order may change). Built a scratch driver (session scratchpad,
not the repo) that walks 19 model headers, then reads the top-table size byte and hashes the
table entries, run over the whole suite with a baseline and a new build.

**Result:** the driver reported changed table multisets on 7 of the 74 BC1 images, and the
baseline stream appeared to hold a 16-entry table with an 8-symbol reference model while the
in-process encoder state said 255 entries — an apparent format corruption that no amount of
source reading reconciled (the encoder/decoder agree, every round-trip passes, the suite is
green).

**Root cause:** the stream actually carries **18** color models, not 16. The encoder and decoder
loops store per endpoint red×3 + green×3 + blue×3 (three context buckets each) = 9 per endpoint
× 2 endpoints = 18, then reference + mask + difference = **21 models total**. The "16" in the
plan (and in older README / code comments) is an arithmetic slip; the scratch driver inherited
it, so its walk ended 13 bytes early: its "reference model" was really the 11th color model, its
"table size byte" was the mask model's count byte (0x0f → "16 entries"), and the "table" it
hashed was the difference model's alphabet — plausible-looking garbage that differs between
builds only where the 255-byte header shrink shifts the window. With the corrected walk (21
models) **all 74 BC1 images have byte-identical table multisets** and identical per-component
payload bits, and the BC4/5 "diffs" were the same misparse (those formats have no top table;
their component-bit check had already passed for every image).

**Kept:** the 18 / 21 counts are corrected in the README and the code comments. Any tool that
parses the stream (the plan's validation, the tile plan's encoder trials, future stream
differs) must walk 21 models for BC1 — the model headers are self-describing, but a wrong model
count does not fail loudly: the drift lands mid-alphabet and reads plausible garbage until
something compares against ground truth.

---

## 25. Per-image tile layout search + per-tile local reference alphabet (implemented, measured, reverted)

**Idea (plan/tile_layout_and_local_reference.md):** two decode-cheap features sharing one
evaluation mechanism. (1) Exp 22 fixed an 8 x 8 tile grid; replace it with a per-image search:
try every `gx = 1, 2, 4, 8, 16, 32, 64` with `gx <= width_blocks`, `gy = 64 / gx`, encode the full
stream for each and emit the smallest (8 x 8 wins a tie, then the lower `layout_log2`). (2) BC1
per-tile local reference alphabet: count the references each tile emits, promote its 8 / 16 / 32
most frequent ones to the front of a permuted copy of the global alphabet, fit a local
`(k, q_escape)` and use it only when `2 + 8*S + 16 + local payload` beats the global payload.
A stream flag selects all-global (zero extra bits) or per-tile decisions; the encoder computes
both exact sizes and emits the smaller one.

**Stage 0 offline study** (`logs/study_layout_localref.csv`, the real pipeline with a forced
grid): per-tile reference entropy **7.043 bits** vs the global 7.49 (the concentration gate
passes), the local option wins on **61/74** images at 8 x 8, layout-only **+0.45%**, combined
**+0.514%** on the BC1 suite.

**Result (74-image BC1 suite + the BC4 / BC5 / BC3 suites, all CPU + GPU round-trips byte-exact):**

| suite | baseline (exp 22-24) | new | gain |
|---|---:|---:|---:|
| BC1 | 1.4907 | **1.4993** | **+0.58%** |
| BC4 | 1.2839 | **1.2876** | +0.29% |
| BC5 | 1.0985 | **1.1007** | +0.20% |
| BC3 | 4.2240 | **4.2972** | +1.73% |

- The BC1 gain clears the layout-only fallback bar (**>= +0.4%**) and the combined +0.5%
  floor, but misses the combined +1.0% acceptance target. The local alphabet contributes only
  about +0.1% on top of the layout search (the study predicted +0.06%); it is exact-size gated,
  so it cannot regress a stream, but it is the first thing to drop if the format is simplified.
- Encoder cost: the full unit-test binary goes 11.7 s -> 36.9 s wall (~3.2x), all of it in
  compression (8 trial encodes + 2 model inits per image). CPU decompression is inside noise
  (ground.png 2323.5 -> 2351.6 MiB/s). No scratch buffer is needed: the winning layout is
  re-encoded once at the end.
- Header: the layout byte has zero net cost in practice (it sits in the existing 4-byte header
  padding); BC5 can grow by 2 bytes in the worst parity case, covered by `packed_bc5_maxsize`.
  `packed_bc1_maxsize` / `packed_bc4_maxsize` are raised by 4 / 2 bytes for the same reason.
- Validation: ASan clean, Metal validation layers clean, BC1 CPU and GPU decode identical,
  including a new synthetic GPU case that forces the local alphabet on.

**Reverted — not shipped.** The implementation worked (all CPU + GPU round-trips byte-exact,
ASan and Metal validation clean, deterministic), but the size gain does not justify the cost:
about **700 lines** changed in `src/bc_packed.c` (plus the Metal mirror and tests), a **3.2x**
encoder-time multiplier, a new header byte in every BC1 / BC4 / BC5 stream (BC3 twice), and a
format break (version 2.0.0) — for **+0.58%** on BC1, with the local-alphabet half of it worth
only ~+0.1%. This is below the plan's +1.0% combined acceptance target and too close to the
+0.5% floor to carry the complexity. The code, tests, shader changes and README updates were
reverted; the stage 0 study (`logs/study_layout_localref.csv`) and the numbers above remain as
the record. If this is ever revisited, start from the layout search alone (the +0.45% part) and
drop the per-tile local alphabet unless it grows beyond a marginal win.

---

## 26. 64-bit multiply in the Metal shader (flat index expansion): backend compiler crash

**Idea:** (GPU decode-speed work, v2.1.11) replace the BC4 / BC5 flat-block expansion loop
(fill `idx[16]` then pack) with one closed form: replicate the 3-bit header value into all 16
fields of the 48-bit index word with a single multiply.

**Result:** `v = (uint64_t)value * 0x0101010101010101ull` crashed the Metal **backend** compiler
deterministically: `newComputePipelineState` for `bcp_decompress_bc4` / `bc5` failed with
"Compilation failed due to an interrupted connection: XPC_ERROR_CONNECTION_INTERRUPTED" after
retries, while the `bc1` kernel compiled and ran in the same session. The offline `metal -c`
frontend compile succeeds — the crash is in the AIR → Metal ISA backend. A step-by-step revert
bisected the whole optimization pass down to this single expression (every other change compiled
and ran). The constant was also wrong on its own: 0x0101...01 is a byte replication (sum of
2^8i), not the 3-bit field replication (sum of 2^3i) the flat word needs.

**Kept (the workaround):** one 32-bit multiply builds the word: `flat24 = value * 0x249249u`
(0x249249 = sum of 8^i for i < 8; value ≤ 7 fills each field without carries), then
`v = flat24 | (flat24 << 24)`. Exactness checked numerically for value 0..7.

**Lesson:** do not use 64-bit integer multiplies in `bc_decompress.metal` — the backend compiler
crashes on the pattern tried here; 32-bit multiplies are fine (`left * BC4_INDEX_DIM` and
kin already compile) and 64-bit shifts are fine (`dict_order_shift` uses them).

---

## 27. Wide 4-byte `bs_refill` in the Metal shader: inliner flip, BC1 −6.9%

**Idea:** (GPU decode-speed work, v2.1.11) mirror the CPU `le_refill` change in `bs_refill`:
fetch 4 bytes per iteration through two aligned u32 loads + a funnel shift instead of up to 8
byte loads, with the byte count of the byte-at-a-time loop preserved exactly.

**Result (M2 Max, 1024×1024, `suite_gpu`):** BC1 12887 → 12002 MiB/s (**−6.9%**) while the
BC4/BC5-only changes around it measured +41%. The mechanism is visible in the AIR call sites
(`metal-objdump`): the original kernels call `decode_symbol` (bc1 ×6, bc45 ×4 + `decode_symbol8`
×4) with `rice_decode`/`bs_refill` inlined inside it; the enlarged `bs_refill` flipped the
frontend's inlining and the kernels ended up calling `rice_decode` (×6) and `bs_refill` (×9)
as outlined functions — every hot-path symbol decode became a real call that forces the
bit-reservoir state through memory (store before the call, reload after). Reverting `bs_refill`
to the byte loop restored the original call shape exactly (verified in the AIR). Secondary
strikes against it: no GPU measurement existed before shipping it (the CPU proxy showed +0.6%
on BC1 only), and the funnel word needed a truncation fix during review to keep the
"bits above `bits_available` are zero" invariant the `rice_decode` ctz relies on.

**Kept:** nothing on the shader side — `bs_refill`, the `model_t` alignment padding + wide
zero-fill, the `write_block` u64 store, the `color_ref_bits` closed form and the top-table tail
zero-fill were all reverted; the BC1 kernel is now the original code. The BC4/BC5-only changes
(vectorized dict-permutation shift, incremental payload packing, dict-hit direct word, flat
closed form, BC45 u64 store) are kept. The CPU `le_refill` wide refill is kept: it is measured
(+8% BC4/BC5, BC1 flat on the CPU benchmark) and the C inliner shows no equivalent flip.

**Final state, measured on the M2 Max (3 runs):** BC1 12820 MiB/s (−0.5%, noise — recovered),
BC4 5294 (+14.7%), BC5 3516 (+12.0%). So the BC45-only changes carry +12–15% of the +41% the
full pass reached; the remaining ~23 points on BC4/BC5 were tied to the shared changes (mostly
the wide refill — BC4/BC5 consume ~2x the bits per block of BC1, so refills are a larger share
of their loop), and re-adding the refill alone flips the inliner shape again (verified: the
single-variable variant reproduces the `rice_decode`/`bs_refill` outlined calls). Not adopted
without a measurement proving BC1 pays for it; the AIR call shape of the shipped kernels is
identical to the original.

**Replicated on the M5 Pro (A/B, 100 runs each, same machine and session):** the shipped
BC45-only kernel against the HEAD original — BC4 8645 → 9831 MiB/s (+13.7%), BC5 5054 → 6106
(+20.8%); BC1 as control (kernel byte-identical in both versions) 15660 → 15822 (+1.0%, within
noise), confirming the machine state was comparable between the two loops. Direction matches
the M2 Max. The absolute values depend on the GPU state (per review, the README's recorded
throughput numbers are not a trustworthy reference; these were measured with the LLM active).

**always_inline follow-up, rejected:** the Metal frontend honors `__attribute__((always_inline))`
(it ignores `[[force_inline]]` with a warning); forcing it on the six hot-path helpers fully
inlines the decode path (AIR-verified: zero calls per symbol, better than the original's one
`decode_symbol` call per symbol). Rejected in review on principle: inlining is the compiler's
call to make, and a forced shape trades a measured risk (kernel size, register pressure) for an
unmeasured one. Do not re-add.

**Lesson:** in the Metal kernels, growing any shared helper can flip the frontend's inlining
decisions for the whole hot path — check the AIR call sites (`metal -c` + `metal-objdump`)
after touching helper sizes, and gate hot-path changes on a GPU measurement, not a CPU proxy.

---

## Open thread (not a failed experiment, just a lead)

The better-VQ-codebook lead is **resolved and closed**: exp. 13 measured the spatially-smooth
order + delta dead (85.7% genuinely-different-centroid transitions) and exp. 15 took the only
real lever in that family (the full-assignment rounds, kept). Do not re-litigate.

The per-row color-predictor lead is **resolved by exp. 17 and closed**: per-row measures zero
payload gain over per-strip (exp. 11) plus a flag-word cost, 0/74 win. Do not re-litigate.

The contextual / joint coding lead is **resolved by exp 19 and kept**: the final cut (three
green-delta context buckets on red/blue only, greens uncontexted) is +1.01% average / 1.4151
byte-weighted, 74/74 improved, CPU decompression neutral, shipped in the tree and mirrored by
the GPU kernels (a second-level context on endpoint 1's green delta was added on top). What
remains of the lead: (1) the uncaptured slice of the colors gap (finer/wider bucket boundaries,
further context candidates — e.g. the previous block's chroma for the current chroma, or the
dropped green contexts re-added with measured per-symbol value); (2) the entropy-coder swap
(Rice → range coder), the only lever that also touches the reference / mask / difference
103–105%-of-floor gaps — a third-party change, gated on approval.
