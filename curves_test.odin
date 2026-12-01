package curves

import "core:mem"
import "core:math"
import "core:math/rand"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
square :: proc(b: ^Builder, x, y, w, h: f32) {
	move_to(b, {x, y})
	line_to(b, {x + w, y})
	line_to(b, {x + w, y + h})
	line_to(b, {x, y + h})
	close(b)
}

@(private = "file")
built :: proc(t: ^testing.T, b: ^Builder) -> (words: []u32, origin: Vec2, extent: f32) {
	ok: bool
	words, origin, extent, ok = build(b)
	testing.expect(t, ok)
	return
}

@(test)
test_winding :: proc(t: ^testing.T) {
	// Three nested squares drawn the same way round, oriented solid, hole,
	// solid.
	b: Builder
	defer builder_destroy(&b)
	square(&b, 0, 0, 30, 30)
	orient(&b, .Solid)
	square(&b, 10, 10, 10, 10)
	orient(&b, .Hole)
	square(&b, 13, 13, 4, 4)
	orient(&b, .Solid)
	words, origin, extent := built(t, &b)
	defer delete(words)
	at :: proc(words: []u32, origin: Vec2, extent: f32, x, y: f32) -> i32 {
		return winding(words, (Vec2{x, y} - origin) / extent)
	}
	outer := at(words, origin, extent, 5, 15)
	testing.expect(t, outer != 0)
	testing.expect_value(t, at(words, origin, extent, 11, 15), 0)
	testing.expect_value(t, at(words, origin, extent, 15, 15), outer)
	testing.expect_value(t, at(words, origin, extent, 40, 15), 0)
	testing.expect_value(t, at(words, origin, extent, 15, -5), 0)
}

// The share of the unit pixel at `px` within w / 2 of the segment a b
// (round ends), by 128 x 128 samples in f64.
@(private = "file")
sampled_band :: proc(px, a, b: [2]f64, w: f64) -> f64 {
	N :: 128
	d := b - a
	l2 := d.x * d.x + d.y * d.y
	inside := 0
	for sy in 0 ..< N {
		for sx in 0 ..< N {
			p := px + {(f64(sx) + 0.5) / N - 0.5, (f64(sy) + 0.5) / N - 0.5}
			t := clamp(((p.x - a.x) * d.x + (p.y - a.y) * d.y) / l2, 0, 1)
			q := a + d * t - p
			if q.x * q.x + q.y * q.y <= w * w / 4 {
				inside += 1
			}
		}
	}
	return f64(inside) / (N * N)
}

// `hairline` at device pixel (x + 0.5, y + 0.5) under `t` (source units to
// pixels: rotation, scale and translation).
@(private = "file")
hairline_at :: proc(words: []u32, origin: Vec2, extent: f32, t: [6]f32, x, y: f32, w: f32) -> f32 {
	// Pixels to source units: t's inverse.
	det := t[0] * t[3] - t[1] * t[2]
	p := Vec2{x + 0.5 - t[4], y + 0.5 - t[5]}
	src := Vec2{(t[3] * p.x - t[2] * p.y) / det, (t[0] * p.y - t[1] * p.x) / det}
	u := Vec2{t[3], -t[1]} / det / extent
	v := Vec2{-t[2], t[0]} / det / extent
	return hairline(words, (src - origin) / extent, u, v, w)
}

@(test)
test_hairline_lines :: proc(t: ^testing.T) {
	// Long open segments at several angles and widths, away from their
	// ends: the coverage is the band's (128 x 128 samples, so within 1/64).
	worst: f64
	for angle in ([5]f32{0, 0.1, 0.4, math.PI / 4, 1.3}) {
		for w in ([3]f32{1, 1.5, 3}) {
			b: Builder
			defer builder_destroy(&b)
			b.outline = true
			dir := Vec2{math.cos(angle), math.sin(angle)}
			a0, a1 := Vec2{50.3, 50.1} - dir * 400, Vec2{50.3, 50.1} + dir * 400
			move_to(&b, a0)
			line_to(&b, a1)
			end_open(&b)
			words, origin, extent, ok := build(&b)
			testing.expect(t, ok)
			defer delete(words)
			for y in 44 ..< 57 {
				for x in 44 ..< 57 {
					got := hairline_at(words, origin, extent, {1, 0, 0, 1, 0, 0}, f32(x), f32(y), w)
					want := sampled_band({f64(x) + 0.5, f64(y) + 0.5}, {f64(a0.x), f64(a0.y)}, {f64(a1.x), f64(a1.y)}, f64(w))
					worst = max(worst, abs(f64(got) - want))
				}
			}
		}
	}
	testing.expectf(t, worst < 1.0 / 64, "worst %v", worst)
}

@(test)
test_hairline_outline :: proc(t: ^testing.T) {
	I :: [6]f32{1, 0, 0, 1, 0, 0}
	// An open V: its closing edge (y = 10, x from 10 to 90) fills but is not
	// drawn; closed, it is, and so are horizontal edges.
	open_v: Builder
	defer builder_destroy(&open_v)
	open_v.outline = true
	move_to(&open_v, {10, 10})
	line_to(&open_v, {50, 90})
	line_to(&open_v, {90, 10})
	end_open(&open_v)
	words, origin, extent, ok := build(&open_v)
	testing.expect(t, ok)
	defer delete(words)
	testing.expect_value(t, hairline_at(words, origin, extent, I, 50, 9.5, 1), 0)
	testing.expect(t, winding(words, (Vec2{50, 20} - origin) / extent) != 0)
	closed: Builder
	defer builder_destroy(&closed)
	closed.outline = true
	move_to(&closed, {10, 10})
	line_to(&closed, {50, 90})
	line_to(&closed, {90, 10})
	close(&closed)
	cwords, corigin, cextent, _ := build(&closed)
	defer delete(cwords)
	testing.expect(t, abs(hairline_at(cwords, corigin, cextent, I, 50, 9.5, 1) - 1) < 1e-3)
	// The fill is the same either way, and as without the outline.
	plain: Builder
	defer builder_destroy(&plain)
	move_to(&plain, {10, 10})
	line_to(&plain, {50, 90})
	line_to(&plain, {90, 10})
	pwords, _, _, _ := build(&plain)
	defer delete(pwords)
	testing.expect_value(t, pwords[4], 0)
	testing.expect_value(t, hairline_at(pwords, origin, extent, I, 50, 49.5, 1), 0)
	for q in ([3]Vec2{{50, 20}, {30, 30}, {50, 9.8}}) {
		r := (q - origin) / extent
		f := Vec2{1, 1} / extent
		testing.expect_value(t, coverage(words, r, f, .Non_Zero), coverage(pwords, r, f, .Non_Zero))
		testing.expect_value(t, coverage(cwords, r, f, .Non_Zero), coverage(pwords, r, f, .Non_Zero))
	}
	testing.expect(t, slice.equal(words[HEADER:words[4]], pwords[HEADER:]))

	// The width stays in pixels under scale and rotation: a segment 4x
	// magnified and turned by 0.3 covers as one drawn at 1:1 along it.
	seg: Builder
	defer builder_destroy(&seg)
	seg.outline = true
	move_to(&seg, {0, 0})
	line_to(&seg, {100, 0})
	end_open(&seg)
	swords, sorigin, sextent, _ := build(&seg)
	defer delete(swords)
	c, s := math.cos(f32(0.3)), math.sin(f32(0.3))
	tr := [6]f32{4 * c, 4 * s, -4 * s, 4 * c, 20.25, 30.5}
	worst: f64
	for y in 60 ..< 90 {
		for x in 120 ..< 160 {
			got := hairline_at(swords, sorigin, sextent, tr, f32(x), f32(y), 1)
			want := sampled_band({f64(x) + 0.5, f64(y) + 0.5}, {20.25, 30.5}, {20.25 + 400 * f64(c), 30.5 + 400 * f64(s)}, 1)
			worst = max(worst, abs(f64(got) - want))
		}
	}
	testing.expectf(t, worst < 1.0 / 64, "worst %v", worst)
}

@(test)
test_marker_coverage :: proc(t: ^testing.T) {
	// Markers of radius 2.5 to 9 px at a fractional center, filled and
	// outlined, against 128 x 128 samples of the true square and disk:
	// the square exact (within the sampling), the circle within a few
	// hundredths (its edge taken as straight across a pixel).
	N :: 128
	worst_square, worst_circle: f64
	for r in ([3]f32{2.5, 4.2, 9}) {
		for outline in ([2]f32{0, 1.5}) {
			cx, cy: f32 = 20.37, 19.81
			u, v := Vec2{1 / r, 0}, Vec2{0, 1 / r}
			for y in 6 ..< 34 {
				for x in 6 ..< 34 {
					rc := (Vec2{f32(x) + 0.5, f32(y) + 0.5} - {cx, cy}) / r
					for circle in ([2]bool{false, true}) {
						got := f64(marker(circle, rc, u, v, outline))
						hits := 0
						for sy in 0 ..< N {
							for sx in 0 ..< N {
								p := [2]f64{f64(x) + (f64(sx) + 0.5) / N - f64(cx), f64(y) + (f64(sy) + 0.5) / N - f64(cy)}
								d := max(abs(p.x), abs(p.y)) if !circle else math.sqrt(p.x * p.x + p.y * p.y)
								lo, hi := f64(r) - f64(outline) / 2, f64(r) + f64(outline) / 2
								inside := d <= f64(r) if outline == 0 else (d <= hi && d >= lo)
								hits += 1 if inside else 0
							}
						}
						e := abs(got - f64(hits) / (N * N))
						if circle {
							worst_circle = max(worst_circle, e)
						} else {
							worst_square = max(worst_square, e)
						}
					}
				}
			}
		}
	}
	testing.expectf(t, worst_square < 1.0 / 64, "square: worst %v", worst_square)
	testing.expectf(t, worst_circle < 0.06, "circle: worst %v", worst_circle)
}

@(test)
test_format :: proc(t: ^testing.T) {
	// One shape's words, built from multiples of 1/16 in an 8 x 8 box on a
	// 4 x 4 grid, so building rounds nothing on any machine. When they
	// change, either the layout did (bump FORMAT if a reader of the old one
	// would misread them) or only what build chooses (update the hash).
	b: Builder
	defer builder_destroy(&b)
	square(&b, 0, 0, 8, 0.5)
	square(&b, 0, 0, 0.5, 8)
	for k in 0 ..< 8 {
		square(&b, 0.5 + 0.5 * f32(k), 1 + 0.75 * f32(k), 1.5, 0.5)
	}
	words, _, extent, ok := build(&b, search = false)
	testing.expect(t, ok && extent == 8)
	defer delete(words)
	testing.expect_value(t, words[0], 4)
	testing.expect_value(t, words[1], 4)
	steps: u32
	for k in 0 ..< 16 {
		steps += words[HEADER + 4 * k + 3]
	}
	testing.expect(t, steps > 0)
	h: u64 = 0xcbf29ce484222325
	for w in words {
		h = (h ~ u64(w)) * 0x100000001b3
	}
	testing.expect_value(t, FORMAT, 2)
	testing.expectf(t, h == 0x6d03412d39845ddc, "words hash %x (%d words)", h, len(words))
}

@(test)
test_full_cell :: proc(t: ^testing.T) {
	// 66,000 thin rectangles across the first column line, at distinct
	// heights in the first row, from the bottom up (their steps in reverse
	// order): the first cell lists their left sides and steps where each
	// crosses the line, 66,000 pieces and 132,000 steps. A tall square at
	// the right keeps the grid at its coarsest (cells 1000 / 64 a side).
	b: Builder
	defer builder_destroy(&b)
	N :: 66_000
	for k := N - 1; k >= 0; k -= 1 {
		square(&b, 0, 1 + f32(k) * (14.0 / N), 20, 0.0001)
	}
	square(&b, 990, 0, 10, 1000)
	words, origin, extent, ok := build(&b, search = false)
	testing.expect(t, ok)
	defer delete(words)
	testing.expect_value(t, words[0], MAX_CELLS)
	testing.expect_value(t, words[HEADER + 1], N)
	testing.expect_value(t, words[HEADER + 3], 2 * N)
	for k in ([3]int{0, N / 2, N - 1}) {
		p := Vec2{12, 1 + f32(k) * (14.0 / N) + 0.00005}
		testing.expect_value(t, abs(winding(words, (p - origin) / extent)), 1)
		testing.expect_value(t, winding(words, (p + {0, 0.0001} - origin) / extent), 0)
	}
}

@(test)
test_grid_follows_the_shape :: proc(t: ^testing.T) {
	// A shape built every frame gets about a cell per four pieces, however
	// long and thin: sizing by its longer side alone left a 12:1 shape about
	// a seventh of them, and each pixel walked the crowded cells' lists.
	TEETH :: 400
	Case :: struct {
		w, h: f32,
	}
	for c in ([3]Case{{1200, 100}, {100, 1200}, {1000, 1000}}) {
		b: Builder
		defer builder_destroy(&b)
		long := c.w >= c.h
		at :: proc(along, across: f32, long: bool) -> Vec2 {
			return long ? Vec2{along, across} : Vec2{across, along}
		}
		extent := max(c.w, c.h)
		height := min(c.w, c.h)
		move_to(&b, at(0, 0, long))
		for k in 0 ..< TEETH {
			along := f32(k) * extent / TEETH
			line_to(&b, at(along, height * (k % 2 == 0 ? 1 : 0.5), long))
		}
		line_to(&b, at(extent, 0, long))
		close(&b)
		words, origin, scale, ok := build(&b, search = false)
		testing.expect(t, ok)
		defer delete(words)
		testing.expectf(t, int(words[0] * words[1]) >= TEETH / 4, "%v by %v cells for %v by %v", words[0], words[1], c.w, c.h)
		// The grid is only where pieces are found: the shape stays the shape.
		inside := (at(extent / 2, height * 0.25, long) - origin) / scale
		outside := (at(extent / 2, height * 1.5, long) - origin) / scale
		testing.expect_value(t, abs(winding(words, inside)), 1)
		testing.expect_value(t, winding(words, outside), 0)
	}
	// With no height to speak of: one row, as many columns as there are, no
	// division by nothing reaching the size.
	b: Builder
	defer builder_destroy(&b)
	for k in 0 ..< 40 {
		square(&b, f32(k) * 25, 0, 20, 0.0001)
	}
	words, _, _, ok := build(&b, search = false)
	testing.expect(t, ok)
	defer delete(words)
	testing.expect_value(t, words[1], 1)
	testing.expectf(t, words[0] >= 40, "%v columns", words[0])
}

@(test)
test_small_box_coverage :: proc(t: ^testing.T) {
	// A box 1/10,000 of the shape's size centered on a sloped edge covers
	// half of itself: its area must not drown in the edge's own size.
	b: Builder
	defer builder_destroy(&b)
	move_to(&b, {0, 0})
	line_to(&b, {1, 0.5})
	line_to(&b, {0, 1})
	words, origin, extent := built(t, &b)
	defer delete(words)
	testing.expect(t, origin == {} && extent == 1)
	for x in ([4]f32{0.1, 0.37, 0.7, 0.93}) {
		cov := coverage(words, {x, 0.5 * x}, {1e-4, 1e-4}, .Non_Zero)
		testing.expectf(t, abs(cov - 0.5) < 2e-3, "at x = %v: %v", x, cov)
	}
}

@(test)
test_footprint :: proc(t: ^testing.T) {
	b: Builder
	defer builder_destroy(&b)
	square(&b, 0, 0, 100, 100)
	words, _, extent := built(t, &b)
	defer delete(words)
	// One pixel = 1 source unit: the Jacobian of shape units by pixels.
	s := 1 / extent
	j := matrix[2, 2]f32{s, 0, 0, s}
	testing.expect_value(t, footprint_of(j), Vec2{s, s})
	// A pixel center 0.2 px inside the left edge.
	rc := Vec2{0.2 * s, 0.5}
	testing.expect(t, abs(coverage_jacobian(words, rc, j, .Non_Zero) - 0.7) < 1e-3)
	testing.expect_value(t, coverage_jacobian(words, rc, j, .Non_Zero), coverage(words, rc, {s, s}, .Non_Zero))
	// Rotated 45 degrees, the footprint box grows by sqrt 2.
	c := math.cos(f32(math.PI / 4)) * s
	rot := matrix[2, 2]f32{c, -c, c, c}
	testing.expect(t, abs(footprint_of(rot).x - math.SQRT_TWO * s) < 1e-6)
}

@(test)
test_cubics_within_tolerance :: proc(t: ^testing.T) {
	// A tighter tolerance makes more quadratics; raised quadratics stay one.
	count :: proc(tol: f32) -> int {
		b: Builder
		defer builder_destroy(&b)
		b.tol = tol
		move_to(&b, {0, 0})
		cubic_to(&b, {0, 100}, {100, 100}, {100, 0})
		return len(b.curves)
	}
	testing.expect(t, count(0.001) > count(1))
	b: Builder
	defer builder_destroy(&b)
	move_to(&b, {0, 0})
	q := Vec2{10, 20}
	cubic_to(&b, q * 2 / 3, Vec2{20, 0} + (q - Vec2{20, 0}) * 2 / 3, {20, 0})
	testing.expect_value(t, len(b.curves), 1)
}

@(test)
test_exact_area :: proc(t: ^testing.T) {
	// A square: an edge pixel covers its inside part, a corner pixel the
	// product, exactly.
	b: Builder
	defer builder_destroy(&b)
	square(&b, 10.3, 10.3, 10.4, 10.4)
	orient(&b, .Solid)
	words, origin, extent := built(t, &b)
	defer delete(words)
	at :: proc(words: []u32, origin: Vec2, extent: f32, x, y: f32) -> f32 {
		return coverage(words, (Vec2{x, y} - origin) / extent, {1, 1} / extent, .Non_Zero)
	}
	near :: proc(a, b: f32) -> bool {return abs(a - b) < 1e-4}
	testing.expect(t, near(at(words, origin, extent, 10.5, 15.5), 0.7))
	testing.expect(t, near(at(words, origin, extent, 10.5, 10.5), 0.49))
	testing.expect(t, near(at(words, origin, extent, 20.5, 20.5), 0.49))
	testing.expect(t, near(at(words, origin, extent, 15.5, 15.5), 1))
	testing.expect(t, near(at(words, origin, extent, 9.5, 15.5), 0))
}

@(test)
test_affine_footprints :: proc(t: ^testing.T) {
	// A disc and an S of quadratics under rotated, skewed and stretched
	// footprints (and one with a horizontal side): coverage against the area
	// 64 x 64 winding samples of the parallelogram find.
	b: Builder
	defer builder_destroy(&b)
	k :: 0.5522848
	r: f32 = 10
	move_to(&b, {r, 0})
	cubic_to(&b, {r, r * k}, {r * k, r}, {0, r})
	cubic_to(&b, {-r * k, r}, {-r, r * k}, {-r, 0})
	cubic_to(&b, {-r, -r * k}, {-r * k, -r}, {0, -r})
	cubic_to(&b, {r * k, -r}, {r, -r * k}, {r, 0})
	move_to(&b, {14, -10})
	quad_to(&b, {30, -14}, {22, 0})
	quad_to(&b, {14, 14}, {30, 10})
	line_to(&b, {30, 12})
	quad_to(&b, {10, 16}, {18, 0})
	quad_to(&b, {26, -12}, {14, -8})
	words, _, extent := built(t, &b)
	defer delete(words)
	feet := [?][2]Vec2{{{1, 0}, {0, 1}}, {{0.96, 0.28}, {-0.28, 0.96}}, {{0.7, 0.7}, {-0.7, 0.7}}, {{1.2, 0.3}, {0.1, 0.8}}, {{3, 0.5}, {-0.2, 0.4}}, {{1, 0}, {0.6, 1}}, {{0.3, -1.4}, {0.9, 0.2}}}
	worst: f32
	for foot in feet {
		u, v := foot[0] * 0.6 / extent, foot[1] * 0.6 / extent
		for gy in 0 ..< 40 {
			for gx in 0 ..< 60 {
				rc := Vec2{(f32(gx) + 0.37) / 60 * 1.05 - 0.02, (f32(gy) + 0.61) / 40 * 0.75 - 0.02}
				got := coverage_affine(words, rc, u, v, .Non_Zero)
				inside := 0
				N :: 64
				for sy in 0 ..< N {
					for sx in 0 ..< N {
						a, bb := (f32(sx) + 0.5) / N - 0.5, (f32(sy) + 0.5) / N - 0.5
						inside += int(winding(words, rc + a * u + bb * v) != 0)
					}
				}
				worst = max(worst, abs(got - f32(inside) / (N * N)))
			}
		}
	}
	// 64 x 64 samples resolve area to about 1/64 along an edge.
	testing.expectf(t, worst < 0.025, "worst %v", worst)
}

@(test)
test_backdrops :: proc(t: ^testing.T) {
	// Polygons in the unit square (so the cell lines are j / n exactly)
	// with corners on the lines and a rounding either side of them: the
	// winding from the cells must match a ray cast against the edges.
	state: u32 = 1
	next :: proc(s: ^u32, n: u32) -> u32 {
		s^ = s^ * 1664525 + 1013904223
		return (s^ >> 8) % n
	}
	near_line :: proc(s: ^u32) -> f32 {
		n := 1 + next(s, MAX_CELLS)
		v := f32(next(s, n + 1)) * (1 / f32(n))
		switch next(s, 3) {
		case 0:
			v = math.nextafter(v, f32(-1))
		case 1:
			v = math.nextafter(v, f32(2))
		}
		return clamp(v, 0, 1)
	}
	wrong := 0
	for _ in 0 ..< 2000 {
		b: Builder
		defer builder_destroy(&b)
		corners: [dynamic]Vec2
		defer delete(corners)
		// A sliver from corner to corner pins the bounds to the unit square.
		for p in ([3]Vec2{{0, 0}, {1, 1}, {0.5, 0.52}}) {
			append(&corners, p)
		}
		append(&corners, Vec2{-1, -1})
		move_to(&b, {0, 0})
		line_to(&b, {1, 1})
		line_to(&b, {0.5, 0.52})
		close(&b)
		for _ in 0 ..< 1 + next(&state, 3) {
			for k in 0 ..< 3 + next(&state, 6) {
				p := Vec2{f32(next(&state, 1000)) / 999, near_line(&state)}
				if next(&state, 4) == 0 {
					p = p.yx
				}
				append(&corners, p)
				if k == 0 {
					move_to(&b, p)
				} else {
					line_to(&b, p)
				}
			}
			close(&b)
			append(&corners, Vec2{-1, -1}) // contour break
		}
		words, origin, extent, ok := build(&b)
		testing.expect(t, ok && origin == {} && extent == 1)
		defer delete(words)
		for yi in 0 ..< 32 {
			for xi in 0 ..< 32 {
				p := Vec2{(f32(xi) + 0.3713) / 32, (f32(yi) + 0.5927) / 32}
				ray: i32
				start := 0
				near := false
				for k in 0 ..< len(corners) {
					if corners[k].x < 0 {
						start = k + 1
						continue
					}
					a, c := corners[k], corners[k + 1] if corners[k + 1].x >= 0 else corners[start]
					if (a.y <= p.y) != (c.y <= p.y) {
						x := a.x + (p.y - a.y) / (c.y - a.y) * (c.x - a.x)
						near ||= abs(x - p.x) < 1e-4
						if x > p.x {
							ray += 1 if c.y > a.y else -1
						}
					}
				}
				// Rounding decides samples on an edge.
				if !near && winding(words, p) != ray {
					wrong += 1

				}
			}
		}
	}
	testing.expect_value(t, wrong, 0)
}

@(test)
test_affine_near_upright :: proc(t: ^testing.T) {
	// A pixel turned a hair off upright over a straight edge: its
	// footprint's top and bottom triangles are thin with steep sides, and
	// their area must not be lost to rounding.
	b: Builder
	defer builder_destroy(&b)
	square(&b, 0, 0, 220, 250)
	words, origin, extent := built(t, &b)
	defer delete(words)
	worst: f32
	for ang in ([3]f32{0.03, -0.01, 0.002}) {
		u := Vec2{math.cos(ang), math.sin(ang)} * 0.8
		v := Vec2{-math.sin(ang), math.cos(ang)} * 0.8
		for k in 0 ..< 40 {
			// Centers across the left edge x = 0, where the area right of
			// it is (x + 0.4) / 0.8 of the pixel, nearly.
			q := Vec2{f32(k) * 0.02 - 0.4, 100}
			got := coverage_affine(words, (q - origin) / extent, u / extent, v / extent, .Non_Zero)
			worst = max(worst, abs(got - clamp((q.x + 0.4) / 0.8, 0, 1)))
		}
	}
	testing.expectf(t, worst < 0.03, "worst %v", worst)
}

@(test)
test_build_rejects_non_finite :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	for bad in ([3]Vec2{{nan, 1}, {1, nan}, {math.inf_f32(1), 0}}) {
		b: Builder
		defer builder_destroy(&b)
		square(&b, 0, 0, 10, 10)
		move_to(&b, {0, 0})
		line_to(&b, bad)
		line_to(&b, {5, 5})
		words, _, _, ok := build(&b)
		testing.expect(t, !ok)
		delete(words)
	}
}

@(test)
test_build_flat_shapes :: proc(t: ^testing.T) {
	// No width or no height: built (nothing covered), never a division by 0.
	for end in ([2]Vec2{{0, 10}, {10, 0}}) {
		for search in ([2]bool{true, false}) {
			b: Builder
			defer builder_destroy(&b)
			move_to(&b, {0, 0})
			line_to(&b, end)
			close(&b)
			words, origin, extent, ok := build(&b, context.allocator, search)
			testing.expect(t, ok)
			testing.expect_value(t, winding(words, (end * 0.5 - origin) / extent + {0.1, 0.1}), 0)
			delete(words)
		}
	}
}

// builder_add_contours builds what the Builder's own calls build: lines,
// cubics (a raised quadratic among them), a closed and an open contour.
@(test)
test_builder_add_contours :: proc(t: ^testing.T) {
	c: Contours
	defer contours_destroy(&c)
	contours_begin(&c, {0, 0})
	contours_line(&c, {8, 0})
	contours_cubic(&c, {9, 3}, {6, 8}, {4, 8})
	contours_quad(&c, {0, 8}, {0, 4})
	contours_end(&c, true, false)
	contours_begin(&c, {2, 2})
	contours_line(&c, {5, 3})
	contours_end(&c, false, false)
	a, b: Builder
	defer builder_destroy(&a)
	defer builder_destroy(&b)
	builder_add_contours(&a, &c, 0, len(c.contours))
	q := cubic_from_quad(Vec2{4, 8}, Vec2{0, 8}, Vec2{0, 4})
	move_to(&b, {0, 0})
	line_to(&b, {8, 0})
	cubic_to(&b, {9, 3}, {6, 8}, {4, 8})
	cubic_to(&b, q[1], q[2], q[3])
	close(&b)
	move_to(&b, {2, 2})
	line_to(&b, {5, 3})
	end_open(&b)
	wa, _, _, oka := build(&a, search = false)
	defer delete(wa)
	wb, _, _, okb := build(&b, search = false)
	defer delete(wb)
	testing.expect(t, oka && okb)
	testing.expect(t, slice.equal(wa, wb))
}

// A curve folded back along itself turns in x and y at one parameter:
// its pieces split there once, so the outline still hides the open
// contour's closing edge and draws every other edge.
@(test)
test_hairline_folded_curve :: proc(t: ^testing.T) {
	I :: [6]f32{1, 0, 0, 1, 0, 0}
	for cubic in ([2]bool{false, true}) {
		b: Builder
		defer builder_destroy(&b)
		b.outline = true
		move_to(&b, {10, 10})
		if cubic {
			cubic_to(&b, {60, 60}, {10, 10}, {60, 60})
			line_to(&b, {10, 10})
		} else {
			quad_to(&b, {60, 60}, {10, 10})
		}
		line_to(&b, {90, 10})
		line_to(&b, {90, 50})
		// Closed by the line from (90, 50) back to (10, 10), not drawn.
		end_open(&b)
		words, origin, extent, ok := build(&b)
		testing.expect(t, ok)
		defer delete(words)
		testing.expectf(t, hairline_at(words, origin, extent, I, 69.5, 39.5, 1) == 0, "cubic %v: the closing edge is drawn", cubic)
		for q in ([3]Vec2{{49.5, 9.5}, {89.5, 29.5}, {19.5, 19.5}}) {
			testing.expectf(t, hairline_at(words, origin, extent, I, q.x, q.y, 1) > 0.5, "cubic %v: the edge at %v is hidden", cubic, q)
		}
	}
}

// A flat shape builds and covers nothing, even a footprint holding it all.
@(test)
test_flat_shape :: proc(t: ^testing.T) {
	b: Builder
	defer builder_destroy(&b)
	move_to(&b, {0, 5})
	line_to(&b, {10, 5})
	close(&b)
	words, _, _, ok := build(&b)
	testing.expect(t, ok)
	defer delete(words)
	testing.expect_value(t, coverage(words, {0.5, 0}, {2, 2}, .Non_Zero), f32(0))
}

@(test)
test_orient_by_area :: proc(t: ^testing.T) {
	// A contour wound as a hole in a solid square clears the square under
	// non-zero; wound the wrong way it stays filled.
	solid :: proc(b: ^Builder) {
		square(b, 0, 0, 100, 100)
		orient(b, .Solid)
	}
	cleared :: proc(t: ^testing.T, b: ^Builder, at: Vec2, loc := #caller_location) {
		words, origin, extent, ok := build(b)
		testing.expect(t, ok, loc = loc)
		defer delete(words)
		cov := coverage(words, (at - origin) / extent, Vec2{0.1, 0.1} / extent, .Non_Zero)
		testing.expectf(t, cov < 0.01, "coverage %v at %v", cov, at, loc = loc)
	}
	// Curves bulging in so far that the control polygon winds the other way.
	{
		b: Builder
		defer builder_destroy(&b)
		solid(&b)
		move_to(&b, {40, 40})
		quad_to(&b, {45, 43.67}, {50, 40})
		quad_to(&b, {44.32, 42.5}, {45, 48.66})
		quad_to(&b, {45.68, 42.5}, {40, 40})
		close(&b)
		orient(&b, .Hole)
		cleared(t, &b, {45, 42.9})
	}
	// An open contour, both ways round: its closing line decides, wherever
	// it lies.
	for mid in ([2]Vec2{{70, 60}, {60, 70}}) {
		b: Builder
		defer builder_destroy(&b)
		solid(&b)
		move_to(&b, {60, 60})
		line_to(&b, mid)
		line_to(&b, {70, 70})
		orient(&b, .Hole)
		close(&b)
		cleared(t, &b, (Vec2{130, 130} + mid) / 3)
	}
}

@(test)
test_hairline_pinned_stationary_endpoint :: proc(t: ^testing.T) {
	b: Builder
	defer builder_destroy(&b)
	b.outline = true
	move_to(&b, {0, 0})
	quad_to(&b, {-1e-6, 0}, {1, 0})
	end_open(&b)
	words, _, _, ok := build(&b)
	testing.expect(t, ok)
	defer delete(words)
	cov := hairline(words, {0, 0}, {0.02, 0}, {0, 0.02}, 1)
	testing.expect(t, cov > 0.2)
	// A tangent whose square underflows is no tangent either.
	testing.expect(t, band_coverage({0, 0}, {-1e-23, 0}, {1, 0}, 1) > 0.5)
}

@(test)
test_build_extent_out_of_range :: proc(t: ^testing.T) {
	// An extent past f32's range, and one whose inverse is: scaled by it every
	// point would be non-finite.
	for pts in ([2][3]Vec2{{{-3e38, 3e38}, {3e38, -3e38}, {3e38, -2.9e38}}, {{0, 0}, {1e-39, 0}, {1e-39, 1e-39}}}) {
		b: Builder
		defer builder_destroy(&b)
		move_to(&b, pts[0])
		line_to(&b, pts[1])
		line_to(&b, pts[2])
		words, _, _, ok := build(&b)
		defer delete(words)
		testing.expect(t, !ok)
	}
}

@(test)
test_build_append_out_of_memory :: proc(t: ^testing.T) {
	b: Builder
	defer builder_destroy(&b)
	move_to(&b, {0, 0})
	line_to(&b, {1, 0})
	line_to(&b, {1, 1})
	buf: [64]u8
	arena: mem.Arena
	mem.arena_init(&arena, buf[:])
	out := make([dynamic]u32, mem.arena_allocator(&arena))
	_, _, ok := build_append(&b, &out)
	testing.expect(t, !ok)
	testing.expect_value(t, len(out), 0)
}

@(test)
test_build_append_outline :: proc(t: ^testing.T) {
	// Appended after other words, a shape keeps the words `build` gives it,
	// its outline too: every offset is from the shape's first word.
	I :: [6]f32{1, 0, 0, 1, 0, 0}
	shape :: proc(b: ^Builder) {
		builder_reset(b)
		b.outline = true
		move_to(b, {10, 10})
		line_to(b, {50, 90})
		line_to(b, {90, 10})
		end_open(b)
		square(b, 120, 10, 40, 40)
	}
	for search in ([2]bool{true, false}) {
		b: Builder
		defer builder_destroy(&b)
		shape(&b)
		words, origin, extent, ok := build(&b, search = search)
		testing.expect(t, ok)
		defer delete(words)
		out: [dynamic]u32
		defer delete(out)
		append(&out, 7, 7, 7)
		for _ in 0 ..< 2 {
			shape(&b)
			o, e, appended := build_append(&b, &out, search)
			testing.expect(t, appended && o == origin && e == extent)
		}
		n := len(words)
		testing.expect_value(t, len(out), 3 + 2 * n)
		testing.expect(t, slice.equal(out[:3], []u32{7, 7, 7}))
		for k in 0 ..< 2 {
			s := out[3 + k * n:][:n]
			testing.expect(t, slice.equal(s, words))
			// The V's closing edge is not drawn; the square's bottom is.
			testing.expect_value(t, hairline_at(s, origin, extent, I, 50, 9.5, 1), 0)
			testing.expect(t, abs(hairline_at(s, origin, extent, I, 140, 9.5, 1) - 1) < 1e-3)
		}
		// The outline is last: room for the words before it only, and
		// nothing is appended.
		testing.expect(t, 0 < words[4] && int(words[4]) < n)
		buf := make([]u8, 4 * int(words[4]))
		defer delete(buf)
		arena: mem.Arena
		mem.arena_init(&arena, buf)
		small := make([dynamic]u32, mem.arena_allocator(&arena))
		shape(&b)
		_, _, appended := build_append(&b, &small, search)
		testing.expect(t, !appended)
		testing.expect_value(t, len(small), 0)
	}
}

@(test)
test_build_append_frame :: proc(t: ^testing.T) {
	// Part of a shape's curves built in the shape's frame: shape units are
	// the shape's, so one map serves both.
	fill :: proc(b: ^Builder, whole: bool) {
		builder_reset(b)
		if whole {
			square(b, 10, 20, 100, 60)
		}
		square(b, 40, 30, 20, 20)
		move_to(b, {70, 40})
		quad_to(b, {90, 75}, {100, 40})
		close(b)
	}
	b: Builder
	defer builder_destroy(&b)
	fill(&b, true)
	words, origin, extent, ok := build(&b)
	testing.expect(t, ok)
	defer delete(words)
	frame := Frame{origin, extent}
	// Its own frame changes nothing.
	out: [dynamic]u32
	defer delete(out)
	fill(&b, true)
	_, _, ok = build_append(&b, &out, frame = frame)
	testing.expect(t, ok && slice.equal(out[:], words))
	clear(&out)
	fill(&b, false)
	o, e, framed := build_append(&b, &out, frame = frame)
	testing.expect(t, framed && o == origin && e == extent)
	part := out[:]
	inv := 1 / extent
	x0, y0, x1, y1 := bounds(part)
	testing.expect_value(t, Vec2{x0, y0}, (Vec2{40, 30} - origin) * inv)
	// The quad peaks at y = 57.5.
	testing.expect_value(t, Vec2{x1, y1}, (Vec2{100, 57.5} - origin) * inv)
	// It covers what it does built alone.
	fill(&b, false)
	alone, ao, ae, _ := build(&b)
	defer delete(alone)
	worst: f32
	for y in 0 ..< 24 {
		for x in 0 ..< 24 {
			q := Vec2{f32(x) * 5 + 0.25, f32(y) * 5 + 0.25}
			testing.expect_value(t, winding(part, (q - origin) * inv), winding(alone, (q - ao) / ae))
			got := coverage(part, (q - origin) * inv, Vec2{2.5, 2.5} * inv, .Non_Zero)
			want := coverage(alone, (q - ao) / ae, Vec2{2.5, 2.5} / ae, .Non_Zero)
			worst = max(worst, abs(got - want))
		}
	}
	testing.expectf(t, worst < 1e-4, "worst %v", worst)
	// Curves leaving the frame, or a frame that maps nothing: false, and
	// `out` unchanged.
	nan := math.nan_f32()
	inf := math.inf_f32(1)
	for f in ([6]Frame{{origin + {1e-3, 0}, extent}, {origin + {0, 1e-3}, extent}, {origin, extent * 0.999}, {origin, nan}, {origin, inf}, {{nan, origin.y}, extent}}) {
		fill(&b, true)
		_, _, framed = build_append(&b, &out, frame = f)
		testing.expectf(t, !framed, "frame %v", f)
		testing.expect_value(t, len(out), len(part))
	}
}

@(test)
test_glsl_format :: proc(t: ^testing.T) {
	// The GLSL twin's layout number is the package's.
	testing.expect(t, strings.contains(GLSL, fmt.tprintf("\n#define CURVES_FORMAT %v\n", FORMAT)))
}

// One to three contours of three to eight lines, quadratics and cubics in
// [10, 90]^2, each closed or left open.
@(private = "file")
random_shape :: proc(b: ^Builder, r: rand.Generator) {
	point :: proc(r: rand.Generator) -> Vec2 {return {10 + 80 * rand.float32(r), 10 + 80 * rand.float32(r)}}
	builder_reset(b)
	for _ in 0 ..< 1 + rand.int_max(3, r) {
		move_to(b, point(r))
		for _ in 0 ..< 3 + rand.int_max(6, r) {
			switch rand.int_max(3, r) {
			case 0:
				line_to(b, point(r))
			case 1:
				quad_to(b, point(r), point(r))
			case:
				cubic_to(b, point(r), point(r), point(r))
			}
		}
		if rand.int_max(2, r) == 0 {
			close(b)
		} else {
			end_open(b)
		}
	}
}

@(test)
test_pieces_append :: proc(t: ^testing.T) {
	// A record of the pieces, and the shape made of it: build_append's words
	// without search, in the curves' own frame or a given one, word for word.
	state := rand.create(0x0c0ffee)
	r := rand.default_random_generator(&state)
	b, g: Builder
	defer builder_destroy(&b)
	defer builder_destroy(&g)
	words, pieces, shape: [dynamic]u32
	defer delete(words)
	defer delete(pieces)
	defer delete(shape)
	for k in 0 ..< 200 {
		f: Maybe(Frame) = Frame{{-20, 5}, 130} if k % 2 == 1 else nil
		random_shape(&b, r)
		// With an outline half the time: the record keeps none, so the
		// shape made of it matches the words built without one.
		b.outline = k % 4 >= 2
		clear(&words)
		clear(&pieces)
		clear(&shape)
		// Records and shapes are appended after what's there.
		append(&pieces, 7, 7, 7)
		append(&shape, 9)
		po, pe, pok := pieces_append(&b, &pieces, f)
		b.outline = false
		o, e, ok := build_append(&b, &words, false, f)
		testing.expect(t, ok && pok)
		testing.expect(t, po == o && pe == e)
		testing.expect(t, slice.equal(pieces[:3], []u32{7, 7, 7}))
		record := pieces[3:]
		n := int(record[1])
		testing.expect(t, !has_grid(record) && has_grid(words[:]))
		testing.expect(t, record[0] == 0 && record[6] == HEADER && len(record) == HEADER + 6 * n)
		// The bounds are the shape's.
		testing.expect(t, slice.equal(record[8:12], words[8:12]))
		// Every piece is monotone, inside the bounds.
		x0, y0, x1, y1 := bounds(record)
		for c in slice.reinterpret([]Curve, record[HEADER:]) {
			for p in ([3]Vec2{c.p1, c.p2, c.p3}) {
				testing.expect(t, x0 <= p.x && p.x <= x1 && y0 <= p.y && p.y <= y1)
			}
			testing.expect(t, min(c.p1.x, c.p3.x) <= c.p2.x && c.p2.x <= max(c.p1.x, c.p3.x))
			testing.expect(t, min(c.p1.y, c.p3.y) <= c.p2.y && c.p2.y <= max(c.p1.y, c.p3.y))
		}
		// g has curves of its own, which grid_append neither reads nor
		// changes.
		builder_reset(&g)
		square(&g, 0, 0, 1, 1)
		testing.expect(t, grid_append(&g, record, &shape))
		testing.expect(t, shape[0] == 9)
		testing.expectf(t, slice.equal(shape[1:], words[:]), "shape %v (framed %v) differs from build_append's", k, f != nil)
		testing.expect_value(t, len(g.curves), 4)
	}
}

@(test)
test_pieces_append_refuses :: proc(t: ^testing.T) {
	// pieces_append is false where build_append is, grid_append for words
	// that aren't a record, and neither touches `out` then.
	b: Builder
	defer builder_destroy(&b)
	out: [dynamic]u32
	defer delete(out)
	append(&out, 5)
	_, _, ok := pieces_append(&b, &out)
	testing.expect(t, !ok)
	square(&b, 10, 10, 20, 20)
	_, _, ok = pieces_append(&b, &out, Frame{{15, 10}, 100})
	testing.expect(t, !ok)
	testing.expect_value(t, len(out), 1)
	builder_reset(&b)
	square(&b, 10, 10, 20, 20)
	words, _, _, built := build(&b, search = false)
	testing.expect(t, built)
	defer delete(words)
	record: [dynamic]u32
	defer delete(record)
	_, _, ok = pieces_append(&b, &record)
	testing.expect(t, ok)
	testing.expect(t, !grid_append(&b, words, &out))
	testing.expect(t, !grid_append(&b, record[:HEADER - 1], &out))
	testing.expect(t, !grid_append(&b, record[:len(record) - 1], &out))
	testing.expect_value(t, len(out), 1)
	testing.expect(t, grid_append(&b, record[:], &out))
	testing.expect(t, slice.equal(out[1:], words))
	// A record in `out` itself, which appending may move.
	clear(&out)
	_, _, ok = pieces_append(&b, &out)
	testing.expect(t, ok)
	shrink(&out)
	at := len(out)
	testing.expect(t, grid_append(&b, out[:], &out))
	testing.expect(t, slice.equal(out[at:], words))
}

@(test)
test_valid :: proc(t: ^testing.T) {
	// Every shape built is valid, with or without search and an outline;
	// a record isn't, nor words cut short or pointing past their end.
	state := rand.create(0x5eed)
	r := rand.default_random_generator(&state)
	b: Builder
	defer builder_destroy(&b)
	words, record: [dynamic]u32
	defer delete(words)
	defer delete(record)
	for k in 0 ..< 200 {
		random_shape(&b, r)
		b.outline = k % 2 == 1
		clear(&words)
		clear(&record)
		_, _, ok := build_append(&b, &words, k % 4 >= 2)
		_, _, pok := pieces_append(&b, &record)
		testing.expect(t, ok && pok)
		w := words[:]
		testing.expectf(t, valid(w), "shape %v (outline %v) isn't valid", k, b.outline)
		testing.expect(t, !valid(record[:]))
		testing.expect(t, !valid(w[:len(w) - 1]))
		n := u32(len(w))
		full := HEADER
		for w[full + 1] == 0 {
			full += 4
		}
		cases := [?]struct {
			at, value: int,
		}{
			{6, int(n) + 1},     // the lists end past the words
			{5, int(n)},         // horizontal pieces past the words
			{1, 0},              // no rows
			{0, MAX_CELLS + 1},  // too many columns
			{full, int(w[6])},   // a cell's pieces past the lists' end
		}
		for c in cases {
			keep := w[c.at]
			w[c.at] = u32(c.value)
			testing.expectf(t, !valid(w), "shape %v with [%v] = %v is valid", k, c.at, c.value)
			w[c.at] = keep
		}
		if o := w[4]; o != 0 {
			// An outline entry at the words' end.
			at, count := w[o], w[o + 1]
			for c in 0 ..< int(w[0] * w[1]) {
				at, count = w[o + 2 * u32(c)], w[o + 2 * u32(c) + 1]
				if count > 0 {
					break
				}
			}
			if count > 0 {
				keep := w[at]
				w[at] = n
				testing.expect(t, !valid(w))
				w[at] = keep
			}
		}
		testing.expect(t, valid(w))
	}
}

@(test)
test_pieces_once :: proc(t: ^testing.T) {
	// pieces_next gives a grid's pieces once each, the builder's own,
	// horizontal ones too (their area the record's, rotated as well, where
	// horizontal pieces add some), and a record's in order; piece_in reads
	// each again at its offset, and piece_count says how many there are.
	state := rand.create(0x0dd1ce)
	r := rand.default_random_generator(&state)
	b: Builder
	defer builder_destroy(&b)
	words, record: [dynamic]u32
	defer delete(words)
	defer delete(record)
	got, want: [dynamic]Curve
	defer delete(got)
	defer delete(want)
	area :: proc(c: Curve, turn := [2]f64{1, 0}) -> f64 {
		// The integral of x dy along the quadratic, turned by `turn`.
		at :: proc(p: Vec2, r: [2]f64) -> [2]f64 {
			return {r.x * f64(p.x) - r.y * f64(p.y), r.y * f64(p.x) + r.x * f64(p.y)}
		}
		q1, q2, q3 := at(c.p1, turn), at(c.p2, turn), at(c.p3, turn)
		x1, x2, x3 := q1.x, q2.x, q3.x
		y1, y2, y3 := q1.y, q2.y, q3.y
		a, bb, cc := x1 - 2 * x2 + x3, 2 * (x2 - x1), x1
		d, e := y1 - 2 * y2 + y3, 2 * (y2 - y1)
		return a * (d / 2 + e / 3) + bb * (2 * d / 3 + e / 2) + cc * (d + e)
	}
	less :: proc(x, y: Curve) -> bool {
		u := transmute([6]u32)x
		v := transmute([6]u32)y
		for k in 0 ..< 6 {
			if u[k] != v[k] {
				return u[k] < v[k]
			}
		}
		return false
	}
	for k in 0 ..< 200 {
		f: Maybe(Frame) = Frame{{-20, 5}, 130} if k % 2 == 1 else nil
		random_shape(&b, r)
		b.outline = k % 4 >= 2
		clear(&words)
		clear(&record)
		_, _, pok := pieces_append(&b, &record, f)
		_, _, ok := build_append(&b, &words, k % 8 >= 4, f)
		testing.expect(t, ok && pok)
		// The builder's pieces.
		clear(&want)
		append(&want, ..b.scratch.pieces[:])
		turn := [2]f64{0.6, 0.8}
		w := words[:]
		clear(&got)
		ats := make(map[u32]bool, context.temp_allocator)
		it := pieces_of(w)
		grid_area, grid_turned: f64
		for c, at in pieces_next(&it) {
			testing.expect(t, !(at in ats))
			ats[at] = true
			testing.expect(t, HEADER + 4 * w[0] * w[1] <= at && at + 6 <= w[6] + 6 * w[5])
			testing.expect(t, piece_in(w, at) == c)
			append(&got, c)
			grid_area += area(c)
			grid_turned += area(c, turn)
		}
		testing.expectf(t, len(got) == piece_count(w) && len(got) == len(want), "shape %v: %v pieces, count %v, built %v", k, len(got), piece_count(w), len(want))
		slice.sort_by(got[:], less)
		slice.sort_by(want[:], less)
		testing.expectf(t, slice.equal(got[:], want[:]), "shape %v's pieces aren't the builder's", k)
		// The record's, in order, and the same area.
		n := int(record[1])
		testing.expect_value(t, piece_count(record[:]), n)
		pieces := slice.reinterpret([]Curve, record[HEADER:])
		rit := pieces_of(record[:])
		m := 0
		record_area, record_turned: f64
		for c, at in pieces_next(&rit) {
			testing.expect(t, at == u32(HEADER + 6 * m) && c == pieces[m] && piece_in(record[:], at) == c)
			record_area += area(c)
			record_turned += area(c, turn)
			m += 1
		}
		testing.expect_value(t, m, n)
		testing.expectf(t, abs(grid_area - record_area) <= 1e-5 * max(abs(record_area), 1e-3), "shape %v: area %v from the grid, %v from the record", k, grid_area, record_area)
		testing.expectf(t, abs(grid_turned - record_turned) <= 1e-5 * max(abs(record_turned), 1e-3), "shape %v turned: area %v from the grid, %v from the record", k, grid_turned, record_turned)
	}
}

@(test)
test_hairline_centre :: proc(t: ^testing.T) {
	// A line just off the pixel centre: the band across it covers all of the
	// pixel but that distance, wherever its ends are. The nearest point's
	// offset q is then mostly rounding (p1 + chord t), which once tilted the
	// normal and left the pixel up to 22 levels short.
	worst: f32
	for e in ([4]f32{2e-6, 1e-5, 3e-5, 1e-3}) {
		for k in 1 ..< 3940 {
			x := f32(k) * 0.2537
			for vertical in ([2]bool{false, true}) {
				p1, p2, p3 := Vec2{-x, e}, Vec2{(1000 - 2 * x) / 2, e}, Vec2{1000 - x, e}
				if vertical {
					p1, p2, p3 = p1.yx, p2.yx, p3.yx
				}
				worst = max(worst, 1 - e - band_coverage(p1, p2, p3, 1))
			}
		}
	}
	testing.expectf(t, worst < 1.0 / 255, "worst %v short", worst)
}
