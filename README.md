# ocurves

Native Odin curve geometry for vector renderers: shapes built as curves
whose coverage of a pixel is computed exactly, on the CPU and (with
`curves.glsl`) on the GPU, and booleans of filled contours that keep their
curves. One package, `curves`, core only (no C library, no other
dependency). MIT licensed ([LICENSE](LICENSE)).

[ovg](https://github.com/defnotmid/ovg) fills its paths, glyphs, strokes and
markers with it, and [o3d](https://github.com/defnotmid/o3d) its curved
shapes and text in 3D.

## What's in it

- **Shapes** (`curves.odin`): a `Builder` takes contours (`move_to`,
  `line_to`, `quad_to`, `cubic_to`, `close`, `end_open`, `orient`) and
  `build` / `build_append` (in its own frame or a given `Frame`) write the
  shape as one block of 32-bit words:
  quadratic pieces, each monotone in x and y, cut into the columns of a grid
  of cells, each cell listing its pieces (inline, so a pixel reads them
  straight through) and its backdrop (the winding number right of it), in
  time linear in the pieces. `pieces_append`
  writes only the monotone pieces, in the same shape units and without the
  grid, for a consumer that integrates them itself. `grid_append` later
  makes that record into the words `build_append` writes without `search`,
  and `has_grid` tells the two apart; `valid` checks words from elsewhere
  before a reader is given them. `pieces_of` / `pieces_next` give either's
  pieces once each, with word offsets `piece_in` reads again
  (`piece_count` of them), for a consumer that integrates them itself.
  Reading the words:
  `coverage` of a box footprint, `coverage_affine` of any parallelogram,
  `coverage_jacobian` from a 3D footprint's Jacobian, `winding` at a point,
  `bounds` and `hairline` (the contours as thin lines); `marker` covers a pixel by a
  square or circle marker without any words. A pixel's coverage
  is the area of its footprint inside the shape, in closed form (Green's
  theorem) over the pieces in the cells it covers plus the backdrop over
  its rows: exact under any affine footprint, and a pixel costs the pieces
  near it, not the shape's size. The layout is documented at the top of
  curves.odin.
- **The GPU twin** (`curves.glsl`, shipped as the string `curves.GLSL`):
  the same reads in GLSL ES 3.0 as [oksl](https://github.com/defnotmid/oksl)
  compiles it, for a host to put ahead of its shader (oksl's
  `Options.prelude`). It binds nothing, and reads any number of shapes
  from one buffer: the shader defines `uint curves_word(uint i)` over the
  buffer holding the words (in oksl, through a readonly pointer in the
  push block).
  Fill rules are the ints `CURVES_NON_ZERO` and `CURVES_EVEN_ODD` (0 and
  1, `Fill_Rule`'s order).
- **Contours** (`contours.odin`): lines and cubics in one flat table (every
  contour's start point and then its segments' points, a line its end and
  a cubic its two controls and end; each segment's kind; a row per
  contour; neighbours share their end point by index), written by
  `contours_begin`, `contours_line`, `contours_cubic`, `contours_quad` (a
  quadratic as the cubic it is) and `contours_end`, copied by range
  (`contours_append`), and read in order with `contour_segments` /
  `segments_next`, which give each segment as the cubic it is (a line's
  controls its thirds); `contours_winding` at a point and `contours_area`,
  a contour's signed area (a line and its reverse cancel exactly).
  `builder_add_contours` builds a shape from them.
- **Fill rules**: `Fill_Rule` (non-zero, even-odd) is what coverage, the
  booleans' operands and `fill_inside` take.
- **Booleans** (`bool.odin`, `bool_kernel.odin`): `bool_run` gives the
  union, difference, intersection or xor of any number of operands (ranges
  of a `Contours` table, each with its fill rule; one operand simplifies),
  and `bool_divide` every face they make, each with the operands it lies
  inside. The result keeps the operands' own curves: each output segment
  is a range of an input line or cubic, cut where the operands meet, and
  the scratch records where each came from. Output contours are
  Solid-wound with holes reversed and never cross, each one boundary, and
  `faces` groups them by region (`bool_run`: the parts of the result joined
  across curves; `bool_divide`: each face), its outline first, then its
  holes. One arrangement of every
  operand's pieces in f64: pieces are cut wherever two come within eps = 8
  f32 ulps of the largest coordinate (a near-set search that drops a pair
  only once it has proved them farther apart), cut points within eps merge
  into vertices, edges along the same curve between the same vertices
  merge with their windings summed, faces are walked and each face's
  winding per operand propagated. Every table is the caller's
  `Bool_Scratch`: no allocation once it is warm (`bool_scratch_init` puts
  all its tables on one allocator). The work is bounded by a
  budget (`DEFAULT_BUDGET`, 4,000,000 kernel cell pairs and snap-round
  points) against degenerate input; every glyph of Bitstream Vera (264)
  and Adwaita Sans (2,915), simplified, takes at most 268 and 8,549.
- **Cubics** (`cubic.odin`): a cubic's point at t, sub-range, extrema,
  bounds, signed area, its split into quadratics within a tolerance and
  the cubic a quadratic is (`cubic_from_quad`), for f32 and f64 points
  alike.

## The format

`FORMAT` numbers the layout of the words `build` writes and `curves.glsl`
reads, and is bumped whenever a reader of one layout would misread the
other's words (`test_format` pins one shape's words). `curves.GLSL` comes
with the words from one package, so a shader compiled from it at load
always matches them; it defines `CURVES_FORMAT` for a shader that wants to
check what it was written against (`#if CURVES_FORMAT != 2` / `#error`).
A renderer that commits shaders compiled ahead of time records the
`FORMAT` it compiled them against and `#assert`s it equals
`curves.FORMAT`, so it refuses to build against an ocurves its shaders
would misread.

FORMAT 2 lists each cell's pieces inline (FORMAT 1 listed indices into one
array of them): a pixel's reads no longer wait on an index before each
piece. On ovg's GPU shape passes (oksl v0.1.18) that took 22 to 23% less
time on an RX 9070 XT (RADV) and 9 to 11% less on an M4, with the same
coverage bit for bit. A grid also keeps its horizontal pieces (no cell
lists them) for `pieces_next`, so the words are x0.94 of FORMAT 1's over
four USGS topo maps' paths and x1.03 to x1.09 over glyphs (built without
and with search); a shape of many horizontal edges, or of pieces crossing
many rows, grows most (at worst x1.69 among those).

## Use

```sh
git clone https://github.com/defnotmid/ocurves
```

```odin
import cv "deps:ocurves"   // -collection:deps=.. (the directory holding ocurves)

b: cv.Builder
defer cv.builder_destroy(&b)
cv.move_to(&b, {0, 0})
cv.line_to(&b, {0, 10})
cv.quad_to(&b, {10, 10}, {10, 0})
cv.close(&b)
words, origin, extent, ok := cv.build(&b)
defer delete(words)
// The coverage of a pixel at p (source units) with sides of 1 unit: shape
// units are the source's divided by extent, starting at origin.
p := [2]f32{4.5, 4.5}
cov := cv.coverage(words, (p - origin) / extent, {1, 1} / extent, .Non_Zero)
```

## Test

```sh
odin test . -vet -strict-style
odin test glsl_test -collection:deps=.. -vet -strict-style   # with oksl cloned beside ocurves
```

`glsl_test` checks `curves.glsl` against `curves.odin`. It compiles the
GLSL with [oksl](https://github.com/defnotmid/oksl) (v0.1.35 in CI) and runs
it on oksl's CPU runner, reading the words through a pointer in the push
block. The inputs are 96 random outlined shapes (open and closed contours,
both fill rules) under six pixel maps (axis-aligned, flipped, rotated,
skewed, zoomed in and out 9x), 32 x 32 pixels each. For every pixel it
compares `coverage_affine`, `winding`, `hairline` and `marker` (filled and
ringed, square and circle). It is its own package because `curves` is core
only.

The package's history before v0.0.1 is ovg's: it was ovg's `curves/`
package and `shaders/curves.slang`, moved as of ovg 9cb03834 (v0.0.42).
`curves.slang`, the readers in Slang, shipped until v0.0.17; `curves.glsl`
replaced it once ovg (v0.0.75) and o3d (v0.0.60) compiled their shaders
with oksl.
ovg's `tools/bool_suite` fuzzes the booleans through its path API.
