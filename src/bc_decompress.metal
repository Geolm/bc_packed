//-----------------------------------------------------------------------------------------------------------------------------
// bc_decompress.metal
//
// GPU mirror of the CPU decompressors of src/bc_packed.c: one thread decompresses one strip of
// a bc_packed stream. The compressed stream is read from a device buffer, the decoded standard
// blocks are written to an output device buffer laid out as a row-major grid of
// width/4 x height/4 blocks:
//   "bcp_decompress_bc1"  the BC1 blocks: two 16-bit 565 endpoint colors followed by the
//                         32-bit indices, 8 bytes per block
//   "bcp_decompress_bc4"  the standard BC4 / BC5 blocks: two 8-bit endpoints followed by the
//   "bcp_decompress_bc5"  48-bit little-endian field of the 16 3-bit indices, 8 bytes per channel
//                         block, the red channel first for BC5 (16 bytes per block)
//
// Dispatch 64 threads, one per strip:
//
//     decode_args_t args = { width, height, (uint64_t)stream_length };
//     encoder.setComputePipelineState(pipeline);   // pipeline built from the "bcp_decompress_bc?" kernel
//     encoder.setBytes(&args, sizeof(args), 2);
//     encoder.setBuffer(stream_buffer, NULL, 0, 0);
//     encoder.setBuffer(output_buffer, NULL, 1, 0);
//     encoder.dispatchThreads(threadgrid(64, 1, 1));
//
// buffer(0): device const uint8_t*  the compressed stream (output of bcp_compress_bc1 / bcp_compress_bc4 / bcp_compress_bc5)
// buffer(1): device uint8_t*        output blocks, width/4 * height/4 * 8 bytes per channel block
// buffer(2): constant decode_args_t
//
// The stream layout parsed here mirrors the CPU compressors / decompressors:
//   BC1       [21 static models][top table size u8][flat index mode + value u8][4-align][strip seed u32]
//             [strip predictor u64][strip dict enable u64][top table u32s][2-align][63 strip offsets u16,
//             deltas in dword units][4-align][strip bitstreams]
//   BC4 / BC5 per channel: [2 endpoint models][endpoint MTF-8 model (9 symbols)][first-index model (8
//             symbols)][index-word dictionary rank model (256 symbols)][64 index models] then
//             [strip seed, 2 bytes per channel][flat index mode + value + MTF-8 enable, 1 byte per
//             channel][4-align][dictionary enable u64 per channel][2-align][63 strip offsets u16,
//             deltas in dword units][4-align][strip bitstreams]
//
// The flat index mode (bit 0 of the mode + value byte, the value in the upper bits) is decided once per
// stream (per channel for BC4 / BC5) in the first pass: 1 when at least one block has identical
// endpoints and every such block holds the same uniform index value (2-bit for BC1, 3-bit per channel
// for BC4 / BC5). A block with identical endpoints then stores no index payload: the header value is
// expanded to all 16 indices, instead of the full index payload.
//
// The endpoint MTF-8 enable (bit 4 of the mode + value byte) is priced per channel: when enabled, each
// block's endpoints are written as one 9-symbol MTF rank (0..7 = the (endpoint0, endpoint1) pair at
// that position of the per-tile 8-entry move-to-front list, 8 = escape to the two endpoint deltas,
// the list updated in either case, cleared per tile); when disabled the two endpoint deltas are
// written as usual and the MTF model in the header is a dummy the decoder never reads from. The
// first index of a non-flat block is the symbol of the per-channel 8-symbol first-index model,
// instead of the raw 3-bit field.
//
// The per-tile index-word dictionary enable (one u64 per channel, u32-aligned after the header
// bytes) selects the tiles whose payload blocks write one 256-symbol rank of the block's 48-bit
// index word instead of the full payload (0..254 = the word at that position of the per-tile
// move-to-front list, 255 = the escape, the full payload below).
//
// On a corrupted stream the kernel cannot report the failure (no error channel): it bails out
// early on a malformed header or decodes garbage on a corrupted bitstream. The CPU decoder
// returns false in both cases (a bitstream overrun only after the whole strip was decoded).
// A valid stream always decodes bit-identically to the CPU version.
//-----------------------------------------------------------------------------------------------------------------------------

#include <metal_stdlib>
using namespace metal;

constant uint NUM_STRIPS = 64; // 64 independent strips, one decoded thread per strip, all formats
constant uint TOP_TABLE_SIZE = 256;
constant uint LE_ALPHABET_SIZE = 256;
constant uint BC4_INDEX_ALPHABET_SIZE = 8; // bc4/bc5 index models: 8 prediction values
constant uint BC4_INDEX_DIM = 8;           // bc4/bc5 index context: the 8 x 8 [left][top] matrix
constant uint BC4_INDEX_CONTEXTS = BC4_INDEX_DIM * BC4_INDEX_DIM;
constant uint BC4_DICT_SIZE = 255;         // bc4/bc5 index-word dictionary: list length, the rank model holds + 1 escape
constant uint LE_MAX_K = 8;
constant uint LE_MAX_GO3_K = 6;
constant uint LE_K_RAW = 1u << 7;
constant uint LE_K_GOLOMB3 = 1u << 6;
constant uint LE_K_PARAM_MASK = 0x0fu;
constant uint LE_K_HUFFMAN = 1u << 5;
constant uint LE_HUFF_SHAPE_COUNT = 15;
constant uint8_t huff_decode_table[LE_HUFF_SHAPE_COUNT * 64] =
{
        0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x34, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x23, 0x08,
        0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x36, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x35, 0x08, 0x11,
        0x08, 0x1a, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x37, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x2b, 0x08, 0x11, 0x08,
        0x1a, 0x08, 0x11, 0x08, 0x2d, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x2c, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x36, 0x08, 0x11, 0x08, 0x1a,
        0x08, 0x11, 0x08, 0x2b, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x2d, 0x08, 0x11, 0x08, 0x1a, 0x08, 0x11, 0x08, 0x2c, 0x08, 0x11, 0x08, 0x1a, 0x08,
        0x11, 0x08, 0x37, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x24, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x2d, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11,
        0x08, 0x24, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x36, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x24, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08,
        0x2d, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x24, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x37, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x2c,
        0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x2e, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x2d, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x2f, 0x08,
        0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x2c, 0x08, 0x11, 0x08, 0x23, 0x08, 0x11, 0x08, 0x2e, 0x08, 0x11, 0x08, 0x22, 0x08, 0x11, 0x08, 0x2d, 0x08, 0x11,
        0x08, 0x23, 0x08, 0x11, 0x08, 0x2f, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x24, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2d, 0x08, 0x19, 0x08,
        0x1b, 0x08, 0x1a, 0x08, 0x24, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x36, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x24, 0x08, 0x19, 0x08, 0x1b,
        0x08, 0x1a, 0x08, 0x2d, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x24, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x37, 0x08, 0x19, 0x08, 0x1b, 0x08,
        0x1a, 0x08, 0x2c, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2e, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2d, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a,
        0x08, 0x2f, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2c, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2e, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08,
        0x2d, 0x08, 0x19, 0x08, 0x1b, 0x08, 0x1a, 0x08, 0x2f, 0x08, 0x19, 0x08, 0x23, 0x08, 0x1a, 0x08, 0x25, 0x08, 0x19, 0x08, 0x24, 0x08, 0x1a, 0x08, 0x2e,
        0x08, 0x19, 0x08, 0x23, 0x08, 0x1a, 0x08, 0x25, 0x08, 0x19, 0x08, 0x24, 0x08, 0x1a, 0x08, 0x2f, 0x08, 0x19, 0x08, 0x23, 0x08, 0x1a, 0x08, 0x25, 0x08,
        0x19, 0x08, 0x24, 0x08, 0x1a, 0x08, 0x2e, 0x08, 0x19, 0x08, 0x23, 0x08, 0x1a, 0x08, 0x25, 0x08, 0x19, 0x08, 0x24, 0x08, 0x1a, 0x08, 0x2f, 0x08, 0x19,
        0x08, 0x24, 0x08, 0x22, 0x08, 0x26, 0x08, 0x19, 0x08, 0x25, 0x08, 0x23, 0x08, 0x27, 0x08, 0x19, 0x08, 0x24, 0x08, 0x22, 0x08, 0x26, 0x08, 0x19, 0x08,
        0x25, 0x08, 0x23, 0x08, 0x27, 0x08, 0x19, 0x08, 0x24, 0x08, 0x22, 0x08, 0x26, 0x08, 0x19, 0x08, 0x25, 0x08, 0x23, 0x08, 0x27, 0x08, 0x19, 0x08, 0x24,
        0x08, 0x22, 0x08, 0x26, 0x08, 0x19, 0x08, 0x25, 0x08, 0x23, 0x08, 0x27, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x24, 0x10, 0x12, 0x11, 0x1b, 0x10,
        0x12, 0x11, 0x2d, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x24, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x36, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12,
        0x11, 0x24, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2d, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x24, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11,
        0x37, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2c, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2e, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2d,
        0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2f, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2c, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2e, 0x10,
        0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2d, 0x10, 0x12, 0x11, 0x1b, 0x10, 0x12, 0x11, 0x2f, 0x10, 0x12, 0x11, 0x23, 0x10, 0x12, 0x11, 0x25, 0x10, 0x12,
        0x11, 0x24, 0x10, 0x12, 0x11, 0x2e, 0x10, 0x12, 0x11, 0x23, 0x10, 0x12, 0x11, 0x25, 0x10, 0x12, 0x11, 0x24, 0x10, 0x12, 0x11, 0x2f, 0x10, 0x12, 0x11,
        0x23, 0x10, 0x12, 0x11, 0x25, 0x10, 0x12, 0x11, 0x24, 0x10, 0x12, 0x11, 0x2e, 0x10, 0x12, 0x11, 0x23, 0x10, 0x12, 0x11, 0x25, 0x10, 0x12, 0x11, 0x24,
        0x10, 0x12, 0x11, 0x2f, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x25, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x2e, 0x10, 0x1a, 0x11, 0x1c, 0x10,
        0x1b, 0x11, 0x25, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x2f, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x25, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b,
        0x11, 0x2e, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x25, 0x10, 0x1a, 0x11, 0x1c, 0x10, 0x1b, 0x11, 0x2f, 0x10, 0x1a, 0x11, 0x24, 0x10, 0x1b, 0x11,
        0x26, 0x10, 0x1a, 0x11, 0x25, 0x10, 0x1b, 0x11, 0x27, 0x10, 0x1a, 0x11, 0x24, 0x10, 0x1b, 0x11, 0x26, 0x10, 0x1a, 0x11, 0x25, 0x10, 0x1b, 0x11, 0x27,
        0x10, 0x1a, 0x11, 0x24, 0x10, 0x1b, 0x11, 0x26, 0x10, 0x1a, 0x11, 0x25, 0x10, 0x1b, 0x11, 0x27, 0x10, 0x1a, 0x11, 0x24, 0x10, 0x1b, 0x11, 0x26, 0x10,
        0x1a, 0x11, 0x25, 0x10, 0x1b, 0x11, 0x27, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x26, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x27, 0x10, 0x1b,
        0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x26, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x27, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x26, 0x10, 0x1b, 0x19,
        0x1d, 0x10, 0x1c, 0x1a, 0x27, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x26, 0x10, 0x1b, 0x19, 0x1d, 0x10, 0x1c, 0x1a, 0x27, 0x18, 0x1c, 0x1a, 0x1e,
        0x19, 0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19,
        0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d, 0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d,
        0x1b, 0x1f, 0x18, 0x1c, 0x1a, 0x1e, 0x19, 0x1d, 0x1b, 0x1f
};
constant int COLOR_DELTA_OFFSET = 1 << 6; // 64: bias of the signed color deltas

// shared by every kernel: the stream carries no width / height / format, the caller provides them
typedef struct
{
    uint32_t width;
    uint32_t height;
    uint64_t input_length;
} decode_args_t;

// mirror of le_model: the decoder only needs the rank table, k and q_escape (no symbol index)
typedef struct
{
    uint8_t alphabet[LE_ALPHABET_SIZE];
    uint8_t k;          // bit 7 = special, bit 6 = raw (0 = Go3), lower bits = parameter
    uint8_t q_escape;
    uint16_t num_symbols;
} model_t;

typedef struct
{
    uint8_t alphabet[BC4_INDEX_ALPHABET_SIZE];
    uint8_t shape;
} model8_t;

// tile columns of the 64-tile grid: 8 for wide images, shrinking so the tiles stay at least
// 4 blocks wide, 1 for the narrowest supported image (the 16 px minimum)
uint tile_grid_x(uint width_blocks)
{
    if (width_blocks >= 32) return 8;
    if (width_blocks >= 16) return 4;
    if (width_blocks >= 8)  return 2;
    return 1;
}

// block bounds of tile [strip_index] of the 64-tile grid, x1 / y1 one past. the even split of
// the block grid covers the image exactly, so images whose block count is not a multiple of
// the tile size lose no rows or columns (the old strip truncation dropped the trailing rows)
typedef struct tile_bounds
{
    uint x0, x1;
    uint y0, y1;
} tile_bounds;

tile_bounds tile_bounds_get(uint strip_index, uint width_blocks, uint height_blocks)
{
    uint gx = tile_grid_x(width_blocks);
    uint gy = NUM_STRIPS / gx;
    uint tx = strip_index % gx;
    uint ty = strip_index / gx;

    return tile_bounds { .x0 = (tx * width_blocks) / gx, .x1 = ((tx + 1) * width_blocks) / gx,
                           .y0 = (ty * height_blocks) / gy, .y1 = ((ty + 1) * height_blocks) / gy };
}

// mirror of le_stream: a 64-bit reservoir buffers bits to keep I/O at byte granularity,
// least significant bit read first
typedef struct
{
    const device uint8_t* buffer;
    uint32_t size;
    uint32_t position;
    uint64_t bit_reservoir;
    uint32_t bits_available;
    bool overrun;
} bit_stream_t;


//-----------------------------------------------------------------------------------------------------------------------------
// pull bytes into the reservoir until it's full enough for any standard read
void bs_refill(thread bit_stream_t* s)
{
    while (s->bits_available <= 56 && s->position < s->size)
    {
        uint32_t byte = (uint32_t)s->buffer[s->position];
        uint32_t bits = s->bits_available;
        uint32_t low = (uint32_t)s->bit_reservoir;
        uint32_t high = (uint32_t)(s->bit_reservoir >> 32);
        low |= (bits < 32) ? (byte << (bits & 31)) : 0;
        high |= (bits < 32) ? ((bits > 24) ? (byte >> (32 - bits)) : 0) : (byte << (bits - 32));
        s->bit_reservoir = (uint64_t)low | ((uint64_t)high << 32);
        s->bits_available += 8;
        s->position++;
    }
}

//-----------------------------------------------------------------------------------------------------------------------------
// reads [num_bits] (1 to 8) least significant bits of the reservoir
uint8_t bs_read_bits(thread bit_stream_t* s, uint32_t num_bits)
{
    if (s->bits_available < num_bits)
    {
        bs_refill(s);
        if (s->bits_available < num_bits)
        {
            s->overrun = true;
            return 0;
        }
    }

    uint32_t value = (uint32_t)(s->bit_reservoir & (((uint64_t)1 << num_bits) - 1));
    s->bit_reservoir >>= num_bits;
    s->bits_available -= num_bits;
    return (uint8_t)value;
}

//-----------------------------------------------------------------------------------------------------------------------------
uint8_t bs_read_byte(thread bit_stream_t* s)
{
    return bs_read_bits(s, 8);
}

//-----------------------------------------------------------------------------------------------------------------------------
// mirror of rice_decode: q = run of ones from the LSB (terminated by a zero), then either a
// raw rank byte (q reached q_escape) or the k remainder bits
uint8_t rice_decode(thread bit_stream_t* s, uint32_t k, uint32_t q_escape)
{
    if (s->bits_available < 32)
        bs_refill(s);

    // count the consecutive ones from the LSB: the index of the first zero. bit 63 is force
    // set in the mask so the count can never run past the 64-bit word (ctz = count trailing zeros)
    uint64_t mask = ~s->bit_reservoir | (((uint64_t)1) << 63);
    uint32_t lo = (uint32_t)mask;
    uint32_t hi = (uint32_t)(mask >> 32);

    // MSL has no 64-bit ctz: count in the low half, or 32 + the high half if the low half is all ones
    uint32_t q = (lo != 0) ? (uint32_t)ctz((int)lo) : ((uint32_t)32u + (uint32_t)ctz((int)hi));

    if (q >= q_escape)
    {
        if (s->bits_available < (q_escape + 1))
        {
            s->overrun = true;
            return 0;
        }

        s->bit_reservoir >>= (q_escape + 1);
        s->bits_available -= (q_escape + 1);
        return bs_read_byte(s);
    }

    uint32_t total_bits = q + 1 + k;
    if ((s->bits_available < total_bits) || (total_bits >= 64))
    {
        s->overrun = true;
        return 0;
    }

    uint32_t val = (uint32_t)s->bit_reservoir;

    s->bit_reservoir >>= total_bits;
    s->bits_available -= total_bits;

    uint32_t r = (val >> (q + 1)) & (((uint32_t)1 << k) - 1);
    return (uint8_t)((q << k) | r);
}

//-----------------------------------------------------------------------------------------------------------------------------
uint8_t golomb3_decode(thread bit_stream_t* s, uint32_t k, uint32_t q_escape)
{
    if (s->bits_available < 32)
        bs_refill(s);

    uint64_t mask = ~s->bit_reservoir | (((uint64_t)1) << 63);
    uint32_t lo = (uint32_t)mask;
    uint32_t hi = (uint32_t)(mask >> 32);
    uint32_t q = (lo != 0) ? (uint32_t)ctz((int)lo) : ((uint32_t)32u + (uint32_t)ctz((int)hi));

    if (q >= q_escape)
    {
        if ((q_escape + 1u) >= 64u || s->bits_available < (q_escape + 1u))
        {
            s->overrun = true;
            return 0;
        }
        s->bit_reservoir >>= (q_escape + 1u);
        s->bits_available -= (q_escape + 1u);
        return bs_read_byte(s);
    }

    uint32_t cut = 1u << k;
    uint32_t short_bits = k + 1u;
    uint32_t prefix_bits = q + 1u;
    if (prefix_bits >= 64u)
    {
        s->overrun = true;
        return 0;
    }

    uint64_t shifted = s->bit_reservoir >> prefix_bits;
    uint32_t v = (uint32_t)(shifted & ((((uint32_t)1) << short_bits) - 1u));
    uint32_t total_bits = prefix_bits + short_bits + ((v < cut) ? 0u : 1u);
    if ((s->bits_available < total_bits) || (total_bits >= 64u))
    {
        s->overrun = true;
        return 0;
    }

    s->bit_reservoir >>= total_bits;
    s->bits_available -= total_bits;

    uint32_t r = (v < cut) ? v : (cut + (((v - cut) << 1) | (uint32_t)((shifted >> short_bits) & 1u)));
    return (uint8_t)(q * (3u << k) + r);
}

//-----------------------------------------------------------------------------------------------------------------------------
uint8_t huffman_decode(thread bit_stream_t* s, uint32_t shape)
{
    if (s->bits_available < 32)
        bs_refill(s);

    uint8_t entry = huff_decode_table[shape * 64u + (uint32_t)(s->bit_reservoir & 0x3fu)];
    uint32_t len = entry >> 3;
    if (s->bits_available < len)
    {
        s->overrun = true;
        return 0;
    }

    s->bit_reservoir >>= len;
    s->bits_available -= len;
    return entry & 7u;
}

//-----------------------------------------------------------------------------------------------------------------------------
// decodes one symbol: read the rank (fixed-width in raw mode, otherwise Rice), then map it
// back through the rank table
uint8_t decode_symbol(thread bit_stream_t* s, const thread model_t* m)
{
    uint8_t index;
    if ((m->k & 0x80) == 0)
        index = rice_decode(s, m->k, m->q_escape);
    else if (m->k & 0x40)
        index = bs_read_bits(s, m->k & LE_K_PARAM_MASK);
    else
        index = golomb3_decode(s, m->k & LE_K_PARAM_MASK, m->q_escape);

    return m->alphabet[index];
}

// mirror of le_decode_symbol for the compact 8-symbol bc4/bc5 index models: the CPU's 256-entry
// rank table is zero-filled past num_symbols, so an out-of-range rank (corrupted stream) reads 0
// there; the 8-entry table cannot, so the bound check emulates it (valid streams always have
// rank < num_symbols, the encoder only writes the ranks of the symbols it fitted)
uint8_t decode_symbol8(thread bit_stream_t* s, const thread model8_t* m)
{
    return m->alphabet[huffman_decode(s, m->shape)];
}

// number of bits to store a color-pair dictionary reference of the block at chain position [position]:
// the reference is the distance minus one in [0, limit - 1] with limit = min(position, 256), so it
// needs ceil(log2(limit)) bits (0 for the first block, 8 once the window of 256 is full)
uint32_t color_ref_bits(uint32_t position)
{
    uint32_t limit = (position < 256) ? position : 256;
    uint32_t bits = 0;
    uint32_t value = 1;
    while (value < limit)
    {
        value <<= 1;
        bits++;
    }
    return bits;
}

//-----------------------------------------------------------------------------------------------------------------------------
// mirror of load_static_model / le_static_model_load
bool load_model(const device uint8_t* input, uint64_t length, thread uint64_t* pos, thread model_t* m)
{
    if (*pos + 3 > length)
        return false;

    uint64_t num_symbols = (uint64_t)input[*pos] + 1;
    uint8_t k = input[*pos + 1];
    uint8_t q_escape = input[*pos + 2];

    uint8_t k_value = k & (uint8_t)LE_K_PARAM_MASK;
    if (k & (uint8_t)LE_K_RAW)
        k = (uint8_t)(0xC0u | ((k_value > LE_MAX_K) ? LE_MAX_K : k_value));
    else if (k & (uint8_t)LE_K_GOLOMB3)
        k = (uint8_t)(0x80u | ((k_value > LE_MAX_GO3_K) ? LE_MAX_GO3_K : k_value));
    else
        k = (k_value > LE_MAX_K) ? (uint8_t)LE_MAX_K : k_value;

    *pos += 3;
    if (*pos + num_symbols > length)
        return false;

    for (uint32_t i = 0; i < LE_ALPHABET_SIZE; ++i)
        m->alphabet[i] = 0;

    for (uint64_t i = 0; i < num_symbols; ++i)
        m->alphabet[i] = input[*pos + i];

    *pos += num_symbols;
    m->k = k;
    m->q_escape = q_escape;
    m->num_symbols = (uint16_t)num_symbols;

    return true;
}

//-----------------------------------------------------------------------------------------------------------------------------
// mirror of load_static_model for the compact 8-symbol bc4/bc5 index models (Huffman only)
bool load_model8(const device uint8_t* input, uint64_t length, thread uint64_t* pos, thread model8_t* m)
{
    if (*pos + 3 > length)
        return false;

    uint8_t symbols = input[*pos];
    uint8_t k = input[*pos + 1];
    uint8_t shape = input[*pos + 2];
    if ((symbols != BC4_INDEX_ALPHABET_SIZE - 1) || !(k & (uint8_t)LE_K_HUFFMAN) ||
        (k & (uint8_t)(LE_K_RAW | LE_K_GOLOMB3)) || (shape >= LE_HUFF_SHAPE_COUNT))
        return false;

    *pos += 3;
    if (*pos + BC4_INDEX_ALPHABET_SIZE > length)
        return false;

    for (uint32_t i = 0; i < BC4_INDEX_ALPHABET_SIZE; ++i)
        m->alphabet[i] = input[*pos + i];

    *pos += BC4_INDEX_ALPHABET_SIZE;
    m->shape = shape;
    return true;
}

//-----------------------------------------------------------------------------------------------------------------------------
// little endian u16 / u32 reads from the stream. The stream aligns strip offsets on u16 and
// top-table / seed / predictor on u32, so read the word directly (cheaper than per-byte gather)
uint16_t read_u16(const device uint8_t* input, uint64_t pos)
{
    return ((const device uint16_t*)input)[pos >> 1];
}

uint32_t read_u32(const device uint8_t* input, uint64_t pos)
{
    return ((const device uint32_t*)input)[pos >> 2];
}

//-----------------------------------------------------------------------------------------------------------------------------
// writes one decoded block (two u16 colors + u32 indices) to the row-major output grid. A block is
// 8 bytes = the two colors packed in one u32 (color0 low word, color1 high word) + the indices u32,
// 8-aligned, so it is stored as two aligned u32 words
void write_block(device uint8_t* output, uint block_index, uint16_t color0, uint16_t color1, uint32_t indices)
{
    device uint32_t* p = (device uint32_t*)(output + block_index * 8);
    p[0] = ((uint32_t)color1 << 16) | (uint32_t)color0;
    p[1] = indices;
}

//-----------------------------------------------------------------------------------------------------------------------------
// mirror of bcp_decompress_bc1: decode one strip of blocks
kernel void bcp_decompress_bc1(const device uint8_t* input [[buffer(0)]],
                                  device uint8_t* output [[buffer(1)]],
                                  constant decode_args_t& args [[buffer(2)]],
                                  uint3 grid_pos [[thread_position_in_grid]])
{
    if (grid_pos.x >= NUM_STRIPS)
        return;

    if ((args.width < 16) || (args.height < 256) || (args.width & 3) || (args.height & 3))
        return;

    const uint strip_id = grid_pos.x;
    const uint height_blocks = args.height / 4;
    const uint width_blocks = args.width / 4;
    const uint64_t length = args.input_length;

    // offset both input and output by run_id so each run reads from and writes to
    // a distinct memory region, exercising DRAM bandwidth instead of staying in L2
    const uint64_t image_size = (uint64_t)width_blocks * (uint64_t)height_blocks * 8;
    input += (uint64_t)grid_pos.y * length;
    output += (uint64_t)grid_pos.y * image_size;

    //-------------------------------------------------------------------------------------------------------------------------
    // load the static models: contextual red, green, and blue per endpoint (3 contexts each) —
    // 18 color slots, 16 distinct — then the index models
    model_t red[6], green[6], blue[6];
    model_t reference_model, mask_model, difference_model;

    thread uint64_t pos = 0;
    for (uint j = 0; j < 2; ++j)
    {
        for (uint c = 0; c < 3; ++c)
            if (!load_model(input, length, &pos, &red[j * 3 + c]))
                return;

        for (uint c = 0; c < 3; ++c)
            if (!load_model(input, length, &pos, &green[j * 3 + c]))
                return;

        for (uint c = 0; c < 3; ++c)
            if (!load_model(input, length, &pos, &blue[j * 3 + c]))
                return;
    }

    if (!load_model(input, length, &pos, &reference_model))
        return;
    if (!load_model(input, length, &pos, &mask_model))
        return;
    if (!load_model(input, length, &pos, &difference_model))
        return;

    //-------------------------------------------------------------------------------------------------------------------------
    // top table + strip seed + predictor flags
    if (pos >= length)
        return;

    uint top_table_size = input[pos++] + 1;
    if (pos + 1 > length)
        return;
    const uint8_t flat_index_byte = input[pos++]; // flat-index mode + value, right after the top-table size
    const bool flat_index_mode = (flat_index_byte & 1) != 0;
    const uint8_t flat_index_value = (uint8_t)((flat_index_byte >> 1) & 3);
    pos = (pos + 3) & ~(uint64_t)3; // 4-byte align

    if (pos + 20 > length)
        return;

    const device uint32_t* input32 = (const device uint32_t*)input;

    uint32_t strip_seed = input32[pos >> 2];
    pos += 4;

    // the predictor is 8 bytes but only 4-aligned right after the seed, so read it as two u32
    uint64_t strip_predictor = ((uint64_t)input32[(pos >> 2) + 1] << 32) | (uint64_t)input32[pos >> 2];
    pos += 8;

    // same for the per-strip color-pair dictionary enable word
    uint64_t strip_dict_enable = ((uint64_t)input32[(pos >> 2) + 1] << 32) | (uint64_t)input32[pos >> 2];
    pos += 8;

    uint32_t top_table[TOP_TABLE_SIZE];
    for (uint i = 0; i < TOP_TABLE_SIZE; ++i)
        top_table[i] = 0;

    for (uint i = 0; i < top_table_size; ++i)
    {
        if (pos + 4 > length)
            return;

        top_table[i] = read_u32(input, pos);
        pos += 4;
    }

    //-------------------------------------------------------------------------------------------------------------------------
    // strip offsets (deltas in dword units), then the strip bitstream of this thread
    pos = (pos + 1) & ~(uint64_t)1; // 2-byte align

    if (pos + (NUM_STRIPS - 1) * 2 >= length)
        return;

    // strip 0 always starts the strip data so its offset is zero and not stored, the stored
    // deltas cover strips 1..N-1
    uint64_t strip_offset = pos + (NUM_STRIPS - 1) * 2;
    strip_offset = (strip_offset + 3) & ~(uint64_t)3; // 4-byte align, as done on encode

    for (uint i = 0; i < strip_id; ++i)
        strip_offset += (uint64_t)read_u16(input, pos + i * 2) * 4;

    if (strip_offset >= length)
        return;

    const uint64_t stream_size = length - strip_offset;
    if (stream_size > 0xFFFFFFFFull)
        return;

    bit_stream_t compressed_stream;
    compressed_stream.buffer = input + strip_offset;
    compressed_stream.size = (uint32_t)stream_size;
    compressed_stream.position = 0;
    compressed_stream.bit_reservoir = 0;
    compressed_stream.bits_available = 0;
    compressed_stream.overrun = false;
    bs_refill(&compressed_stream);

    //-------------------------------------------------------------------------------------------------------------------------
    // decode the strip block by block, zigzag order
    // seed "previous block" of the strip: the two 16-bit 565 colors packed in strip_seed, color[0] in the low word
    uint16_t previous_color0 = (uint16_t)strip_seed;
    uint16_t previous_color1 = (uint16_t)(strip_seed >> 16);
    const bool use_top = ((strip_predictor >> strip_id) & 1) != 0;
    const bool dict_enabled = ((strip_dict_enable >> strip_id) & 1) != 0;
    const tile_bounds tb = tile_bounds_get(strip_id, width_blocks, height_blocks);
    const uint tile_width = tb.x1 - tb.x0;

    // the output is read back for the top prediction: the two endpoint colors of a block are packed in one u32
    const device uint32_t* output_colors32 = (const device uint32_t*)output; // already offset by run_id

    // thread-local sliding dictionary of the last 256 decoded endpoint color pairs of the zigzag chain:
    // a fixed ring buffer keyed by chain position (mirrors COLOR_DICT_SIZE in src/bc_packed.c)
    uint32_t dict[256];
    for (uint i = 0; i < 256; ++i)
        dict[i] = 0;

    for (uint y = tb.y0; y < tb.y1; ++y)
    {
        for (uint x = 0; x < tile_width; ++x)
        {
            uint zigzag_x = tb.x0 + ((y & 1) ? x : tile_width - x - 1);
            uint block_index = y * width_blocks + zigzag_x;
            uint position = (y - tb.y0) * tile_width + x;

            uint16_t current_color0 = 0;
            uint16_t current_color1 = 0;

            // color payload: an enabled strip writes a 1-bit flag, then either a dictionary reference
            // (copy the two endpoint colors of the referenced block, skipping the six delta symbols)
            // or the six deltas; a disabled strip writes the six deltas directly, no flag
            uint8_t match = dict_enabled ? bs_read_bits(&compressed_stream, 1) : 0;
            if (match)
            {
                uint8_t ref = bs_read_bits(&compressed_stream, color_ref_bits(position));
                uint32_t pair = dict[(position - ref - 1) & 255];
                current_color0 = (uint16_t)pair;
                current_color1 = (uint16_t)(pair >> 16);
            }
            else
            {
                // first scanline of a tile is always predicted from the seed via the zigzag-previous chain,
                // after that a top-flagged tile is predicted from the row above, same zigzag position
                uint16_t reference_color0 = previous_color0;
                uint16_t reference_color1 = previous_color1;

                if (use_top && y > tb.y0)
                {
                    uint32_t previous_colors = output_colors32[((uint64_t)(y - 1) * width_blocks + zigzag_x) * 2];
                    reference_color0 = (uint16_t)previous_colors;
                    reference_color1 = (uint16_t)(previous_colors >> 16);
                }

                int first_green_delta = 0;
                for (uint j = 0; j < 2; ++j)
                {
                    uint16_t reference_color = (j == 0) ? reference_color0 : reference_color1;

                    uint8_t reference_red = (uint8_t)((reference_color >> 11) & 0x1F);
                    uint8_t reference_green = (uint8_t)((reference_color >> 5) & 0x3F);
                    uint8_t reference_blue = (uint8_t)(reference_color & 0x1F);

                    // endpoint 0's green is uncontexted, endpoint 1's is contextual on the sign of endpoint 0's
                    uint8_t green_context = (j == 0) ? 0 : ((first_green_delta < 0) ? 0 : ((first_green_delta > 0) ? 1 : 2));
                    uint8_t green_symbol = decode_symbol(&compressed_stream, &green[j * 3 + green_context]);

                    // red and blue delta are based on green delta
                    int dgreen_orig = (int)green_symbol - COLOR_DELTA_OFFSET;
                    if (j == 0)
                        first_green_delta = dgreen_orig;
                    uint8_t chroma_context = (dgreen_orig < 0) ? 0 : ((dgreen_orig > 0) ? 1 : 2);

                    uint8_t delta_red = decode_symbol(&compressed_stream, &red[j * 3 + chroma_context]);
                    uint8_t delta_blue = decode_symbol(&compressed_stream, &blue[j * 3 + chroma_context]);

                    int dgreen_halved = dgreen_orig / 2;

                    int current_red = (int)reference_red + ((int)delta_red - COLOR_DELTA_OFFSET) + dgreen_halved;
                    int current_green = (int)reference_green + dgreen_orig;
                    int current_blue = (int)reference_blue + ((int)delta_blue - COLOR_DELTA_OFFSET) + dgreen_halved;

                    uint16_t current_color = (uint16_t)(((current_red & 0x1F) << 11) | ((current_green & 0x3F) << 5) | (current_blue & 0x1F));

                    if (j == 0)
                        current_color0 = current_color;
                    else
                        current_color1 = current_color;
                }
            }

            // a flat block (identical endpoints, reconstructed exactly like the encoder sees the source) in
            // mode 1 stores no index payload: the header value is expanded to all 16 indices; otherwise
            // the full reference + mask + differences
            uint32_t indices;
            if ((current_color0 == current_color1) && flat_index_mode)
                indices = (uint32_t)flat_index_value * 0x55555555u;
            else
            {
                uint8_t reference = decode_symbol(&compressed_stream, &reference_model);
                uint8_t mask = decode_symbol(&compressed_stream, &mask_model);

                uint32_t difference = 0;
                for (uint j = 0; j < 4; ++j)
                    if (mask & (1 << j))
                        difference |= (uint32_t)decode_symbol(&compressed_stream, &difference_model) << (j * 8);

                indices = difference ^ top_table[reference];
            }

            write_block(output, block_index, current_color0, current_color1, indices);

            dict[position & 255] = ((uint32_t)current_color1 << 16) | (uint32_t)current_color0;

            // the previous block of the zigzag chain becomes the block just decoded
            previous_color0 = current_color0;
            previous_color1 = current_color1;
        }
    }
}


//-----------------------------------------------------------------------------------------------------------------------------
// bcp_decompress_bc45: GPU mirror of bcp_decompress_bc45 (src/bc_packed.c) for the BC4 / BC5
// stream — one thread decompresses one strip, the standard block layout is: two 8-bit endpoints
// followed by the 48-bit little-endian field of the 16 3-bit indices, 8 bytes per channel block,
// the red channel first for BC5. [NumChannels] is 1 for BC4, 2 for BC5, so both kernels share
// the same body with compile-time-sized model arrays.
//
// mirror of bc4_endpoint_predict (src/bc_packed.c): the first row of a strip is predicted from
// the chain-previous block (the strip seed for the first block), a row start from the top block
// only, and every other block from the 2D predictor previous + top - top_previous
uint8_t bc4_endpoint_predict(bool first_row, bool row_start, uint8_t prev, uint8_t top, uint8_t top_prev)
{
    if (first_row)
        return prev;
    if (row_start)
        return top;

    return (uint8_t)(prev + top - top_prev);
}

// mirror of bc4_index_context (src/bc_packed.c): the 8 x 8 [left][top] matrix context, a
// missing neighbor (first row, row start) defaults to 0
uint8_t bc4_index_context(uint8_t left, uint8_t top)
{
    return (uint8_t)(left * BC4_INDEX_DIM + top);
}

// mirror of mtf_touch (src/bc_packed.c): move [pair] to the front of the 8-entry endpoint-pair
// MTF list, inserting it if new; the list holds distinct pairs, the oldest one is dropped once
// it is full. [list] must hold the 8 entries, [count] the number of valid ones
void mtf_touch(thread uint16_t* list, thread uint* count, uint16_t pair)
{
    uint at = 0;
    bool found = false;
    for (uint i = 0; i < *count; ++i)
    {
        if (list[i] == pair)
        {
            at = i;
            found = true;
            break;
        }
    }

    if (found)
    {
        for (uint j = at; j > 0; --j)
            list[j] = list[j - 1];
    }
    else if (*count < 8)
    {
        for (uint j = *count; j > 0; --j)
            list[j] = list[j - 1];
        (*count)++;
    }
    else
    {
        for (uint j = 7; j > 0; --j)
            list[j] = list[j - 1];
    }

    list[0] = pair;
}

// byte [rank] of the 255-entry recency permutation held as 32 little-endian u64 lanes
uint8_t dict_order_get(const thread uint64_t* order, uint rank)
{
    return (uint8_t)(order[rank >> 3] >> ((rank & 7u) * 8u));
}

// moves the bytes [0, rank) of the permutation up by one (order[j] = order[j - 1] for j = rank..1):
// the u64 lanes shift as whole groups with a byte carry between them, so a promotion costs rank / 8
// + 1 iterations instead of rank. The caller writes order byte 0 afterwards
void dict_order_shift(thread uint64_t* order, uint rank)
{
    uint top = rank >> 3;
    uint rem = rank & 7u;
    uint64_t carry = 0;

    for (uint g = 0; g <= top; ++g)
    {
        uint64_t cur = order[g];
        uint64_t shifted;

        if ((g == top) && (rem == 0))
            shifted = (cur & ~0xFFull) | carry; // only byte 0 receives the carry, the rest stays
        else
        {
            shifted = (cur << 8) | carry;
            if (g == top) // rem != 0: the top group keeps its bytes above the moved ones
            {
                uint64_t low = (rem == 7) ? ~0ull : ((1ull << (8u * (rem + 1))) - 1);
                shifted = (cur & ~low) | (shifted & low);
            }
        }

        order[g] = shifted;
        carry = cur >> 56;
    }
}

// mirror of bc4_dict_touch (src/bc_packed.c) without the lookup map: [rank] < BC4_DICT_SIZE
// promotes the list position (the permutation shifts only), otherwise [new_word] takes a
// fresh slot (the tail slot is evicted once the list is full). [word] holds the fixed slots,
// [order] the recency permutation as 32 little-endian u64 lanes covering the 256 bytes
// (order byte i = slot of rank i, byte 255 never used), [count] the valid entries
void bc4_dict_touch(thread uint8_t* word, thread uint64_t* order, thread uint* count,
                    const thread uint8_t* new_word, uint rank)
{
    if (rank < BC4_DICT_SIZE)
    {
        uint8_t slot = dict_order_get(order, rank);
        dict_order_shift(order, rank);
        order[0] = (order[0] & ~0xFFull) | slot;
        return;
    }

    uint c = *count;
    uint slot = (c < BC4_DICT_SIZE) ? c : dict_order_get(order, BC4_DICT_SIZE - 1);
    for (uint j = 0; j < 6; ++j)
        word[slot * 6 + j] = new_word[j];
    dict_order_shift(order, (c < BC4_DICT_SIZE) ? c : (BC4_DICT_SIZE - 1));
    order[0] = (order[0] & ~0xFFull) | (uint64_t)slot;
    *count = (c < BC4_DICT_SIZE) ? c + 1 : BC4_DICT_SIZE;
}

// mirror of bc4_decode_index_payload (src/bc_packed.c): the first index with its 8-symbol
// model, then each index xored with its intra-block prediction. The 3-bit indices are packed
// into the returned 48-bit word as they decode, so the caller needs no intermediate idx[16] array
uint64_t bc4_decode_index_payload(thread bit_stream_t* s, const thread model8_t* first_index,
                                  const thread model8_t* index)
{
    uint64_t v = (uint64_t)decode_symbol8(s, first_index) & 7;

    for (uint i = 1; i < 16; ++i)
    {
        // the missing neighbor of the pixel (first row, row start) defaults to 0
        uint8_t left = ((i & 3) == 0) ? 0 : (uint8_t)((v >> (3 * (i - 1))) & 7);
        uint8_t top = (i < 4) ? 0 : (uint8_t)((v >> (3 * (i - 4))) & 7);
        uint8_t p = ((i & 3) == 0) ? top : left;

        uint8_t sym = (uint8_t)(p ^ decode_symbol8(s, &index[bc4_index_context(left, top)]));
        v |= ((uint64_t)sym & 7) << (3 * i);
    }

    return v;
}

template <uint NumChannels>
void bc45_decode_strip(const device uint8_t* input,
                       device uint8_t* output,
                       constant decode_args_t& args,
                       uint3 grid_pos)
{
    if ((args.width < 16) || (args.height < 256) || (args.width & 3) || (args.height & 3) || (grid_pos.x >= NUM_STRIPS))
        return;

    const uint strip_id = grid_pos.x;
    const uint height_blocks = args.height / 4;
    const uint width_blocks = args.width / 4;
    const uint64_t length = args.input_length;

    // offset both input and output by run_id so each run reads from and writes to
    // a distinct memory region, exercising DRAM bandwidth instead of staying in L2
    const uint64_t image_size = (uint64_t)width_blocks * (uint64_t)height_blocks * 8 * NumChannels;
    input += (uint64_t)grid_pos.y * length;
    output += (uint64_t)grid_pos.y * image_size;

    //-------------------------------------------------------------------------------------------------------------------------
    // load the static models: per channel, the 2 endpoint models (256 symbols), the endpoint
    // MTF-8 model (9 symbols, a dummy 1-symbol model when the channel's MTF is disabled), the
    // first-index model (8 symbols), the index-word dictionary rank model (256 symbols, a dummy
    // 1-symbol model when no tile of the channel is enabled) then the 64 compact index models
    model_t endpoint[NumChannels][2];
    model_t mtf[NumChannels];
    model_t dict_rank[NumChannels];
    model8_t first_index[NumChannels];
    model8_t index[NumChannels][BC4_INDEX_CONTEXTS];

    thread uint64_t pos = 0;
    for (uint c = 0; c < NumChannels; ++c)
    {
        for (uint e = 0; e < 2; ++e)
            if (!load_model(input, length, &pos, &endpoint[c][e]))
                return;

        if (!load_model(input, length, &pos, &mtf[c]))
            return;

        if (!load_model8(input, length, &pos, &first_index[c]))
            return;

        if (!load_model(input, length, &pos, &dict_rank[c]))
            return;

        for (uint i = 0; i < BC4_INDEX_CONTEXTS; ++i)
            if (!load_model8(input, length, &pos, &index[c][i]))
                return;
    }

    // strip seed: 2 bytes per channel, endpoint 0 then endpoint 1
    if (pos + 2 * NumChannels > length)
        return;

    uint8_t seed[NumChannels][2];
    for (uint c = 0; c < NumChannels; ++c)
    {
        for (uint e = 0; e < 2; ++e)
            seed[c][e] = input[pos++];
    }

    // flat-index mode + value + endpoint MTF-8 enable: one byte per channel
    // (mode | value << 1 | mtf << 4), after the seeds, before the 2-align
    if (pos + NumChannels > length)
        return;

    bool flat_mode[NumChannels];
    uint8_t flat_value[NumChannels];
    bool mtf_enable[NumChannels];
    for (uint c = 0; c < NumChannels; ++c)
    {
        uint8_t flat_byte = input[pos++];
        flat_mode[c] = (flat_byte & 1) != 0;
        flat_value[c] = (flat_byte >> 1) & 7;
        mtf_enable[c] = (flat_byte >> 4) != 0;
    }

    // index-word dictionary enable: one uint64 per channel, bit i = tile i, a contiguous block
    // after the header bytes
    bool dict_enable[NumChannels];
    pos = (pos + 3) & ~(uint64_t)3; // u32-aligned in the stream, so read the words directly

    if (pos + 8 * NumChannels > length)
        return;

    for (uint c = 0; c < NumChannels; ++c)
    {
        uint64_t enable = (uint64_t)read_u32(input, pos) | ((uint64_t)read_u32(input, pos + 4) << 32);
        pos += 8;
        dict_enable[c] = ((enable >> strip_id) & 1) != 0;
    }

    //-------------------------------------------------------------------------------------------------------------------------
    // strip offsets (deltas in dword units), then the strip bitstream of this thread
    pos = (pos + 1) & ~(uint64_t)1; // 2-byte align

    if (pos + (NUM_STRIPS - 1) * 2 >= length)
        return;

    // strip 0 always starts the strip data so its offset is zero and not stored, the stored
    // deltas cover strips 1..N-1
    uint64_t strip_offset = pos + (NUM_STRIPS - 1) * 2;
    strip_offset = (strip_offset + 3) & ~(uint64_t)3; // 4-byte align, as done on encode

    for (uint i = 0; i < strip_id; ++i)
        strip_offset += (uint64_t)read_u16(input, pos + i * 2) * 4;

    if (strip_offset >= length)
        return;

    const uint64_t stream_size = length - strip_offset;
    if (stream_size > 0xFFFFFFFFull)
        return;

    bit_stream_t compressed_stream;
    compressed_stream.buffer = input + strip_offset;
    compressed_stream.size = (uint32_t)stream_size;
    compressed_stream.position = 0;
    compressed_stream.bit_reservoir = 0;
    compressed_stream.bits_available = 0;
    compressed_stream.overrun = false;
    bs_refill(&compressed_stream);

    //-------------------------------------------------------------------------------------------------------------------------
    // decode the strip block by block, zigzag order
    // seed "previous block" of the strip: one byte per channel and endpoint
    uint8_t prev_e[NumChannels][2], top_e[NumChannels][2], top_prev_e[NumChannels][2];
    for (uint c = 0; c < NumChannels; ++c)
    {
        for (uint e = 0; e < 2; ++e)
        {
            prev_e[c][e] = seed[c][e];
            top_e[c][e] = 0;
            top_prev_e[c][e] = 0;
        }
    }

    // the MTF list is cleared per tile: one thread decodes one tile, so this is the whole state
    uint16_t mtf_pair[2][8];
    uint mtf_count[2];
    for (uint c = 0; c < NumChannels; ++c)
        mtf_count[c] = 0;

    // the index-word dictionary is cleared per tile too: the words stay in fixed slots and
    // dict_order[c][i] is the slot of rank i, mirroring bc4_dict (src/bc_packed.c); the decoder
    // keeps no lookup map (the rank names the list position directly)
    thread uint8_t dict_word[NumChannels][BC4_DICT_SIZE][6];
    // the recency permutation as 32 little-endian u64 lanes: 256 bytes cover the 255 slots
    thread uint64_t dict_order[NumChannels][32];
    thread uint dict_count[NumChannels];
    for (uint c = 0; c < NumChannels; ++c)
        dict_count[c] = 0;

    const tile_bounds tb = tile_bounds_get(strip_id, width_blocks, height_blocks);
    const uint tile_width = tb.x1 - tb.x0;

    // the output is read back for the top prediction: the two endpoints of a channel block
    // sit in the low bytes of one u32 (the block is 8-aligned)

    for (uint y = tb.y0; y < tb.y1; ++y)
    {
        for (uint x = 0; x < tile_width; ++x)
        {
            // zig-zag pattern, same chain as BC1
            uint zigzag_x = tb.x0 + ((y & 1) ? x : tile_width - x - 1);
            const bool first_row = (y == tb.y0);
            const bool row_start = (x == 0);
            const uint64_t block_index = (uint64_t)y * width_blocks + zigzag_x;

            for (uint c = 0; c < NumChannels; ++c)
            {
                device uint8_t* b = output + (block_index * NumChannels + c) * 8;
                uint64_t v;

                if (!first_row)
                {
                    const device uint32_t* t = (const device uint32_t*)(output + ((uint64_t)(y - 1) * width_blocks + zigzag_x) * NumChannels * 8 + c * 8);
                    uint32_t top = t[0];
                    top_e[c][0] = (uint8_t)(top & 0xFF);
                    top_e[c][1] = (uint8_t)((top >> 8) & 0xFF);
                }

                // endpoint payload: with MTF, the 9-symbol rank of the block's endpoint pair
                // (0..7 = the pair at that list position, 8 = escape to the two wrapped deltas
                // against the strip-chain predictor, the list updated in either case); without
                // MTF, the two deltas only
                uint8_t e[2];
                if (mtf_enable[c])
                {
                    uint8_t rank = decode_symbol(&compressed_stream, &mtf[c]);

                    if (rank < 8)
                    {
                        uint16_t pair = mtf_pair[c][rank];
                        e[0] = (uint8_t)(pair & 0xFF);
                        e[1] = (uint8_t)(pair >> 8);
                    }
                    else
                    {
                        for (uint j = 0; j < 2; ++j)
                        {
                            uint8_t pred = bc4_endpoint_predict(first_row, row_start, prev_e[c][j], top_e[c][j], top_prev_e[c][j]);

                            e[j] = (uint8_t)(pred + decode_symbol(&compressed_stream, &endpoint[c][j]));
                        }
                    }

                    mtf_touch(mtf_pair[c], &mtf_count[c], (uint16_t)(((uint16_t)e[1] << 8) | (uint16_t)e[0]));
                }
                else
                {
                    for (uint j = 0; j < 2; ++j)
                    {
                        uint8_t pred = bc4_endpoint_predict(first_row, row_start, prev_e[c][j], top_e[c][j], top_prev_e[c][j]);

                        e[j] = (uint8_t)(pred + decode_symbol(&compressed_stream, &endpoint[c][j]));
                    }
                }

                // index payload: with the dictionary enabled for the tile, one 256-symbol rank of
                // the block's 48-bit index word (0..254 = the word at that move-to-front position,
                // expanded into the index field; 255 = the escape, the full payload below, the
                // word inserted at the front of the list); otherwise the full payload. a flat
                // block (identical endpoints, reconstructed exactly like the encoder sees the
                // source) in mode 1 stores no index payload at all: the header value is expanded
                // to all 16
                if ((e[0] == e[1]) && flat_mode[c])
                {
                    // the value replicated in all 16 three-bit fields: 0x249249 replicates it in
                    // eight fields, the second copy shifts it up. No 64-bit multiply here: it
                    // crashes the Metal backend compiler
                    uint32_t flat24 = flat_value[c] * 0x249249u;
                    v = (uint64_t)flat24 | ((uint64_t)flat24 << 24);
                }
                else if (dict_enable[c])
                {
                    uint rank = decode_symbol(&compressed_stream, &dict_rank[c]);

                    if (rank < BC4_DICT_SIZE)
                    {
                        // the entry's three-bit fields tile the word: the packed word is the entry
                        // itself, no per-index expansion and repack
                        const thread uint8_t* w = &dict_word[c][dict_order_get(&dict_order[c][0], rank)][0];
                        v = 0;
                        for (uint j = 0; j < 6; ++j)
                            v |= ((uint64_t)w[j]) << (8 * j);

                        bc4_dict_touch(&dict_word[c][0][0], &dict_order[c][0], &dict_count[c], w, rank);
                    }
                    else
                    {
                        v = bc4_decode_index_payload(&compressed_stream, &first_index[c], &index[c][0]);

                        thread uint8_t w[6];
                        for (uint j = 0; j < 6; ++j)
                            w[j] = (uint8_t)(v >> (8 * j));

                        bc4_dict_touch(&dict_word[c][0][0], &dict_order[c][0], &dict_count[c], w, BC4_DICT_SIZE);
                    }
                }
                else
                {
                    v = bc4_decode_index_payload(&compressed_stream, &first_index[c], &index[c][0]);
                }

                // the standard block: two endpoints + the 48-bit little-endian index field, as one aligned u64
                uint32_t lo32 = (uint32_t)e[0] | ((uint32_t)e[1] << 8) | ((uint32_t)v << 16);
                uint32_t hi32 = (uint32_t)(v >> 16);
                *(device uint64_t*)b = (uint64_t)lo32 | ((uint64_t)hi32 << 32);

                if (!first_row)
                {
                    top_prev_e[c][0] = top_e[c][0];
                    top_prev_e[c][1] = top_e[c][1];
                }
                prev_e[c][0] = e[0];
                prev_e[c][1] = e[1];
            }
        }
    }
}

kernel void bcp_decompress_bc4(const device uint8_t* input [[buffer(0)]],
                               device uint8_t* output [[buffer(1)]],
                               constant decode_args_t& args [[buffer(2)]],
                               uint3 grid_pos [[thread_position_in_grid]])
{
    bc45_decode_strip<1>(input, output, args, grid_pos);
}

kernel void bcp_decompress_bc5(const device uint8_t* input [[buffer(0)]],
                               device uint8_t* output [[buffer(1)]],
                               constant decode_args_t& args [[buffer(2)]],
                               uint3 grid_pos [[thread_position_in_grid]])
{
    bc45_decode_strip<2>(input, output, args, grid_pos);
}
