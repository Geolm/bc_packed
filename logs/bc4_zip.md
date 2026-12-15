# BC4 : bc_packed vs zip -9 baseline on raw standard BC4

General-purpose compressor baseline for the bc_packed BC4 stream ratios. Measured 2026-11-12
on the six-image `images/bc4` suite (v1.0.2); the bc_packed column re-measured 2026-12-15 on
v3.0.0 (per-model Go3 + Huffman on all 8-symbol index models).

**Method:** raw blocks built with stb_dxt v1.13 (`stb_compress_dxt_block`'s BC4 path, red
channel) exactly as the image suite builds them; `zip -9` per file; compressed size read from
the deflate entry (`unzip -v`), no container overhead. Ratio = raw bytes / compressed bytes —
the same numerator as the project's stream ratios, so the columns are directly comparable.

| Image | Size | Raw bytes | zip -9 bytes | zip ratio | bc_packed ratio | bc_packed stream bytes |
|---|---|---:|---:|---:|---:|---:|
| grey_roof_tiles_02_ao_1k.png | 1024×1024 | 524,288 | 504,935 | 1.0383 | 1.1889 | 440,992 |
| patterned_cobblestone_ao_1k.png | 1024×1024 | 524,288 | 516,041 | 1.0160 | 1.1107 | 472,052 |
| red_brick_ao_1k.png | 1024×1024 | 524,288 | 495,479 | 1.0581 | 1.1780 | 445,064 |
| rough_wood_ao_1k.png | 1024×1024 | 524,288 | 516,923 | 1.0142 | 1.1622 | 451,136 |
| Metal002_4K_Roughness.png | 4096×4096 | 8,388,608 | 8,031,124 | 1.0445 | 1.2571 | 6,672,824 |
| font_atlas.png | 1748×1748 | 1,527,752 | 596,663 | 2.5605 | 2.5211 | 605,988 |
| **average (per image)** | | | | **1.2886** | **1.4030** | |
| **byte-weighted** | | 12,013,512 | 10,661,165 | **1.1268** | **1.3219** | 9,088,056 |

## Notes

- v3.0.0 stream deltas from the previous v2.1.0 column: −11,308 B (grey_roof),
  −8,052 B (patterned_cobblestone), −8,880 B (red_brick), −10,744 B (rough_wood),
  −205,996 B (Metal002 4K), −29,516 B (font_atlas). All 65 8-symbol index models per channel
  use Huffman on all six images, which accounts for most of the gain; the per-model Go3
  option from v2.2.0 is also part of the current streams.
- bc_packed beats zip -9 on the five real-content maps by +9.3% to +20.4% (byte-weighted
  +17.3% across all six maps), up from +7.5% to +16.8% (+13.9% byte-weighted) in v2.1.0.
  AO / roughness content is ~99.9% unique 8-byte blocks (red_brick: 65,442 / 65,536 distinct;
  the 4K roughness map: 1,047,560 / 1,048,576), which leaves deflate no LZ material — only
  weak statistical compression. MTF-8 and the index-word dictionary stay off for all five
  (the exact per-tile pricing keeps the plain payload).
- zip -9 still wins narrowly on the font atlas, 2.5605 vs 2.5211: the gap has shrunk from
  +14.3% (v2.0.0) to +6.5% (v2.1.0) and now +1.5%. The atlas's index-word dictionary remains
  enabled on all tiles (and MTF-8 on), while Huffman recovers another 29,516 B from the
  remaining index payload. What remains is the escape payload of the unique words plus the
  endpoint stream, where deflate's 32 KB window still reaches farther than a per-tile list of
  255 words.
- The atlas is a small share of the raw bytes (12.7%), so its zip advantage does not flip the
  simple per-image average (the metric the image suite reports): bc_packed is ahead by +8.9%
  (1.4030 vs 1.2886), up from +5.6% in v2.1.0. The README's "all compression ratios are
  better than zlib" claim holds for the BC4 suite average, as for the original four AO maps,
  BC1, BC5, and BC4 on a byte-weighted basis (+17.3%).
