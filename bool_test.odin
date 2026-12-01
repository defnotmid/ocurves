package curves

import "base:runtime"
import "core:math"
import "core:math/rand"
import "core:mem"
import "core:testing"

@(private = "file")
line_cubic :: proc(a, b: [2]f64) -> [4][2]f64 {
	return {a, a + (b - a) / 3, a + (b - a) * (2.0 / 3), b}
}

@(test)
test_snap_epsilon :: proc(t: ^testing.T) {
	eps, delta := snap_epsilon(1)
	testing.expect_value(t, eps, math.pow(2, f64(-20)))
	testing.expect_value(t, delta, eps / 4)
	// 1000-unit art: about 5e-4. Doubling M doubles eps exactly.
	e1000, _ := snap_epsilon(1000)
	testing.expect_value(t, e1000, math.pow(2, f64(-11)))
	e2, _ := snap_epsilon(2000)
	testing.expect_value(t, e2, 2 * e1000)
	z, _ := snap_epsilon(0)
	testing.expect_value(t, z, 0)
}

@(test)
test_monotone_pieces :: proc(t: ^testing.T) {
	pieces: [dynamic]Piece
	defer delete(pieces)
	// An S curve turning twice in y and once in x.
	q := [4][2]f64{{0, 0}, {3, 4}, {-1, -4}, {2, 0}}
	monotone_pieces(q, false, 7, 1, 1e-9, &pieces)
	testing.expect(t, len(pieces) >= 3)
	prev := 0.0
	for p in pieces {
		testing.expect_value(t, p.t0, prev)
		prev = p.t1
		// Monotone in x and y.
		dx, dy := p.p[3].x - p.p[0].x, p.p[3].y - p.p[0].y
		prev_pt := p.p[0]
		for k in 1 ..= 64 {
			c := cubic_at(p.p, f64(k) / 64)
			testing.expect(t, (c.x - prev_pt.x) * dx >= -1e-9 && (c.y - prev_pt.y) * dy >= -1e-9)
			prev_pt = c
		}
		// The piece is the source over its range.
		d := cubic_at(p.p, 0.5) - cubic_at(q, (p.t0 + p.t1) / 2)
		testing.expect(t, abs(d.x) < 1e-9 && abs(d.y) < 1e-9)
		testing.expect(t, p.row == 7 && p.operand == 1 && !p.line)
	}
	testing.expect_value(t, prev, 1)
	// Backtracking handles along a line become line pieces.
	clear(&pieces)
	monotone_pieces({{0, 0}, {3, 3}, {-1, -1}, {2, 2}}, false, 0, 0, 1e-9, &pieces)
	for p in pieces {
		testing.expect(t, p.line)
	}
}

@(test)
test_curve_winding :: proc(t: ^testing.T) {
	// Chords against the ray from the origin, half-open in y.
	Case :: struct {
		a, b: [2]f64,
		w:    i32,
	}
	cases := [?]Case {
		{{1, -1}, {1, 1}, 1},
		{{1, 1}, {1, -1}, -1},
		{{-1, -1}, {-1, 1}, 0}, // left of the point
		{{1, 0}, {1, 1}, 1}, // starts on the ray's line, which counts as below
		{{1, -1}, {1, 0}, 0}, // ends on it: both below
		{{1, 1}, {2, 2}, 0},
		{{1, -1}, {2, -2}, 0},
		{{-1, -1}, {3, 1}, 1}, // crosses right of the point
	}
	for c in cases {
		w, on := curve_winding(line_cubic(c.a, c.b), {0, 0}, 1e-12)
		testing.expectf(t, w == c.w && !on, "%v -> %v: %d", c.a, c.b, w)
	}
	// A circle of four cubics: 1 inside, even with the ray through a joint,
	// 0 outside.
	K :: 0.5522847498
	r := 10.0
	circle := [4][4][2]f64 {
		{{r, 0}, {r, r * K}, {r * K, r}, {0, r}},
		{{0, r}, {-r * K, r}, {-r, r * K}, {-r, 0}},
		{{-r, 0}, {-r, -r * K}, {-r * K, -r}, {0, -r}},
		{{0, -r}, {r * K, -r}, {r, -r * K}, {r, 0}},
	}
	wind :: proc(circle: [4][4][2]f64, q: [2]f64) -> (w: i32, on: bool) {
		for c in circle {
			cw, con := curve_winding(c, q, 1e-9)
			w += cw
			on ||= con
		}
		return
	}
	for q in ([?][2]f64{{0, 0}, {5, 0}, {-3, 7}, {9.9, 0}}) {
		w, on := wind(circle, q)
		testing.expectf(t, abs(w) == 1 && !on, "%v: %d", q, w)
	}
	for q in ([?][2]f64{{11, 0}, {-10.1, 0}, {8, 8}, {0, 20}}) {
		w, _ := wind(circle, q)
		testing.expectf(t, w == 0, "%v: %d", q, w)
	}
	_, on := wind(circle, {r, 0})
	testing.expect(t, on)
}

@(private = "file")
piece_of :: proc(q: [4][2]f64, line: bool) -> Piece {
	return {p = q, t0 = 0, t1 = 1, line = line}
}

@(test)
test_near_runs_fixtures :: proc(t: ^testing.T) {
	s: Kernel_Scratch
	defer kernel_scratch_destroy(&s)
	runs: [dynamic]Run
	defer delete(runs)
	tol := 1e-6
	budget := max(int)
	// A raised quadratic bulge peaking at y = 1 touches the bar at y = 1
	// (one run around x = 1) and misses the bar at y = 1.5.
	bulge := piece_of({{0, 0}, {2.0 / 3, 4.0 / 3}, {4.0 / 3, 4.0 / 3}, {2, 0}}, false)
	bar := piece_of(line_cubic({0, 1}, {2, 1}), true)
	testing.expect(t, near_runs(&bulge, &bar, tol, tol / 4, &s, &runs, &budget))
	testing.expect_value(t, len(runs), 1)
	testing.expect(t, runs[0].s0 < 0.5 && runs[0].s1 > 0.5 && runs[0].t0 < 0.5 && runs[0].t1 > 0.5)
	clear(&runs)
	high := piece_of(line_cubic({0, 1.5}, {2, 1.5}), true)
	near_runs(&bulge, &high, tol, tol / 4, &s, &runs, &budget)
	testing.expect_value(t, len(runs), 0)
	// A crossing: one point run where the lines meet.
	clear(&runs)
	a := piece_of(line_cubic({0, 0}, {4, 4}), true)
	b := piece_of(line_cubic({0, 3}, {4, -1}), true)
	near_runs(&a, &b, tol, tol / 4, &s, &runs, &budget)
	testing.expect_value(t, len(runs), 1)
	testing.expect(t, runs[0].point && abs((runs[0].s0 + runs[0].s1) / 2 - 0.375) < 1e-6)
	// Collinear partial overlaps, either way round: one overlap run over
	// the shared stretch.
	for flip in ([2]bool{false, true}) {
		clear(&runs)
		c := piece_of(line_cubic({0, 0}, {10, 0}), true)
		d := piece_of(line_cubic({4, 0}, {14, 0}) if !flip else line_cubic({14, 0}, {4, 0}), true)
		near_runs(&c, &d, tol, tol / 4, &s, &runs, &budget)
		testing.expect_value(t, len(runs), 1)
		testing.expect(t, !runs[0].point)
		testing.expect(t, abs(runs[0].s0 - 0.4) < 1e-6 && abs(runs[0].s1 - 1) < 1e-6)
		testing.expect(t, abs(runs[0].t0 - 0) < 1e-6 && abs(runs[0].t1 - 0.6) < 1e-6 if !flip else abs(runs[0].t0 - 0.4) < 1e-6 && abs(runs[0].t1 - 1) < 1e-6)
	}
}

// Random pairs of monotone pieces against dense samples: every pair of
// points closer than tol - delta lies in a run, and each run's middle pair
// is close.
@(test)
test_near_runs_fuzz :: proc(t: ^testing.T) {
	s: Kernel_Scratch
	defer kernel_scratch_destroy(&s)
	runs: [dynamic]Run
	defer delete(runs)
	pieces: [dynamic]Piece
	defer delete(pieces)
	gen := rand.create(7)
	r := rand.default_random_generator(&gen)
	tol := 0.02
	delta := tol / 4
	budget := max(int)
	N :: 96
	for _ in 0 ..< 300 {
		pair: [2]Piece
		for k in 0 ..< 2 {
			clear(&pieces)
			q: [4][2]f64
			for &p in q {
				p = {rand.float64(r) * 2, rand.float64(r) * 2}
			}
			line := rand.float64(r) < 0.3
			if line {
				q = line_cubic(q[0], q[3])
			}
			monotone_pieces(q, line, 0, 0, 1e-12, &pieces)
			pair[k] = pieces[0]
		}
		clear(&runs)
		near_runs(&pair[0], &pair[1], tol, delta, &s, &runs, &budget)
		for i in 0 ..= N {
			for j in 0 ..= N {
				u, v := f64(i) / N, f64(j) / N
				d := piece_at(&pair[0], u) - piece_at(&pair[1], v)
				if math.sqrt(d.x * d.x + d.y * d.y) > tol - delta {
					continue
				}
				inside := false
				for run in runs {
					if u >= run.s0 - 1e-9 && u <= run.s1 + 1e-9 && v >= run.t0 - 1e-9 && v <= run.t1 + 1e-9 {
						inside = true
					}
				}
				testing.expectf(t, inside, "pair %v near at %v, %v not in a run %v", pair, u, v, runs[:])
				if !inside {
					return
				}
			}
		}
		for run in runs {
			d := piece_at(&pair[0], (run.s0 + run.s1) / 2) - piece_at(&pair[1], (run.t0 + run.t1) / 2)
			if run.point {
				testing.expectf(t, math.sqrt(d.x * d.x + d.y * d.y) <= 2 * tol, "point run %v middle far", run)
			}
		}
	}
}

// Scaling the input by 2^k scales tol with it and leaves every run's
// parameters bitwise unchanged.
@(test)
test_near_runs_scale :: proc(t: ^testing.T) {
	s: Kernel_Scratch
	defer kernel_scratch_destroy(&s)
	base, scaled: [dynamic]Run
	defer delete(base)
	defer delete(scaled)
	budget := max(int)
	q := [4][2]f64{{0, 0}, {1, 3}, {2, -2}, {3, 1}}
	l := [4][2]f64{{0, 1}, {1, 0.5}, {2, 0}, {3, -0.5}}
	for k in ([?]f64{-20, -7, 3, 15}) {
		f := math.pow(2, k)
		a := piece_of(q, false)
		b := piece_of(l, true)
		clear(&base)
		near_runs(&a, &b, 1e-3, 1e-3 / 4, &s, &base, &budget)
		for i in 0 ..< 4 {
			a.p[i] *= f
			b.p[i] *= f
		}
		clear(&scaled)
		near_runs(&a, &b, 1e-3 * f, 1e-3 * f / 4, &s, &scaled, &budget)
		testing.expect_value(t, len(scaled), len(base))
		for r, i in base {
			if i < len(scaled) {
				testing.expectf(t, scaled[i] == r, "2^%v: %v vs %v", k, scaled[i], r)
			}
		}
	}
	testing.expect(t, len(base) > 0)
}

// A point exactly on the curve with no tolerance: the halving stops where
// f64 can't split a cell and reports it on the curve. (1, 1) is the line's
// middle, which both halves hold: the search towards it from the left
// steps right every time, the stack's deepest (54).
@(test)
test_curve_winding_on_curve :: proc(t: ^testing.T) {
	_, on := curve_winding(line_cubic({0, 0}, {2, 2}), {1, 1}, 0)
	testing.expect(t, on)
	_, on = curve_winding({{0, 0}, {1, 2}, {3, 2}, {4, 0}}, {2, 1.5}, 0)
	testing.expect(t, on)
}

// A curve that is a point at q holds it under any tolerance: one below 0 or
// NaN counts as 0 (else no cell was small enough and every one was halved).
@(test)
test_curve_winding_bad_tolerance :: proc(t: ^testing.T) {
	q := [2]f64{3, 4}
	for tol in ([2]f64{-1, math.nan_f64()}) {
		w, on := curve_winding({q, q, q, q}, q, tol)
		testing.expect_value(t, w, 0)
		testing.expect(t, on)
	}
}

// A straight cubic along a line, its controls uneven so only it is halved:
// every leaf pairs the line's whole range with a stretch of the cubic, and
// the leaves make one overlap run, whatever order the search left them in.
@(test)
test_near_runs_one_overlap :: proc(t: ^testing.T) {
	s: Kernel_Scratch
	defer kernel_scratch_destroy(&s)
	runs: [dynamic]Run
	defer delete(runs)
	budget := max(int)
	tol := 1e-6
	line := piece_of(line_cubic({0, 0}, {10, 0}), true)
	for c in ([?][2]f64{{0.5, 9.9}, {9.7, 0.2}, {3, 4}, {0.01, 0.02}}) {
		cubic := piece_of({{0, 0}, {c[0], 0}, {c[1], 0}, {10, 0}}, false)
		clear(&runs)
		near_runs(&line, &cubic, tol, tol / 4, &s, &runs, &budget)
		testing.expectf(t, len(runs) == 1 && !runs[0].point, "controls %v: %v", c, runs[:])
		if len(runs) == 1 {
			r := runs[0]
			testing.expectf(t, r.s0 == 0 && r.s1 == 1 && r.t0 == 0 && r.t1 == 1, "controls %v: %v", c, r)
		}
	}
}

// bool_run's regions: a ring (a square with a square hole) with an island in
// its hole, and a square touching the ring at a corner. Simplified, they are
// three regions, each its Solid outline then its holes; the corner square
// touches the ring at one point only, so it is a region of its own, and the
// ring's hole is the ring's although it is a contour of its own.
@(test)
test_bool_regions :: proc(t: ^testing.T) {
	c: Contours
	defer contours_destroy(&c)
	square :: proc(c: ^Contours, x0, y0, x1, y1: f32, hole: bool) {
		contours_begin(c, {x0, y0})
		contours_line(c, {x1, y0})
		contours_line(c, {x1, y1})
		contours_line(c, {x0, y1})
		contours_end(c, true, false)
		if (contours_area(c, len(c.contours) - 1) > 0) == hole {
			contours_reverse(c, len(c.contours) - 1)
		}
	}
	// The hole first, so it is traced before its outline.
	square(&c, 2, 2, 8, 8, true)
	square(&c, 0, 0, 10, 10, false)
	square(&c, 4, 4, 6, 6, false)
	square(&c, 10, 10, 14, 14, false)
	s: Bool_Scratch
	defer bool_scratch_destroy(&s)
	budget := DEFAULT_BUDGET
	inputs := [1]Bool_Input{{0, u32(len(c.contours)), .Non_Zero}}
	testing.expect_value(t, bool_run(&s, &c, inputs[:], .Union, &budget), Bool_Error.None)
	testing.expect_value(t, len(s.faces), 3)
	testing.expect_value(t, len(s.out.contours), 4)
	holes, at := 0, u32(0)
	for r in s.faces {
		testing.expect_value(t, r.x, at)
		at = r.x + r.y
		for i in 0 ..< r.y {
			a := contours_area(&s.out, int(r.x + i))
			testing.expect(t, (a > 0) == (i == 0))
			holes += int(a < 0)
		}
	}
	testing.expect_value(t, holes, 1)
	// The rows are in the order of their points, so a table appended row
	// by row keeps each segment's source (out_row, out_t) at its index.
	for i in 1 ..< len(s.out.contours) {
		a, b := s.out.contours[i - 1], s.out.contours[i]
		testing.expect(t, int(b.start) == int(a.start) + contour_points(&s.out, i - 1) && b.seg == a.seg + a.segs)
	}
	testing.expect(t, len(s.out_row) == len(s.out.kinds) && len(s.out_t) == len(s.out.kinds))
	// The region holding (1, 1) holds the ring's hole; (5, 5) and (12, 12)
	// lie in regions of one contour.
	for q in ([3][2]f64{{1, 1}, {5, 5}, {12, 12}}) {
		n := 0
		for r in s.faces {
			if w, _ := contours_winding(&s.out, int(r.x), int(r.y), q); w != 0 {
				n += 1
				testing.expect_value(t, r.y, 2 if q.x == 1 else 1)
			}
		}
		testing.expect_value(t, n, 1)
	}
}

// Divide's faces meet vertex to vertex: where two squares sit side by side
// on a wider one, the point between them is a corner of all three faces,
// though the wide one's top edge runs straight through it.
@(test)
test_bool_divide_shared_vertices :: proc(t: ^testing.T) {
	c: Contours
	defer contours_destroy(&c)
	square :: proc(c: ^Contours, x0, y0, x1, y1: f32) {
		contours_begin(c, {x0, y0})
		contours_line(c, {x1, y0})
		contours_line(c, {x1, y1})
		contours_line(c, {x0, y1})
		contours_end(c, true, false)
	}
	square(&c, 0, 10, 20, 20)
	square(&c, 0, 0, 10, 10)
	square(&c, 10, 0, 20, 10)
	s: Bool_Scratch
	defer bool_scratch_destroy(&s)
	budget := DEFAULT_BUDGET
	inputs := [3]Bool_Input{{0, 1, .Non_Zero}, {1, 1, .Non_Zero}, {2, 1, .Non_Zero}}
	testing.expect_value(t, bool_divide(&s, &c, inputs[:], &budget), Bool_Error.None)
	testing.expect_value(t, len(s.faces), 3)
	for r in s.faces {
		corner := false
		for i in 0 ..< r.y {
			ct := s.out.contours[r.x + i]
			for p in s.out.pts[ct.start:][:contour_points(&s.out, int(r.x + i))] {
				corner ||= p == {10, 10}
			}
		}
		testing.expectf(t, corner, "a face %v lacks the shared corner (10, 10)", r)
	}
}

@(test)
test_bool_emit_split_seam :: proc(t: ^testing.T) {
	c: Contours
	defer contours_destroy(&c)
	// Outer box [0, 100] x [0, 100].
	contours_begin(&c, {0, 0})
	contours_line(&c, {100, 0})
	contours_line(&c, {100, 100})
	contours_line(&c, {0, 100})
	contours_end(&c, true, false)
	// D-shaped contour inside the box: a cubic arch split at its top y-extremum (t = 0.5) plus a closing line.
	contours_begin(&c, {20, 40})
	contours_cubic(&c, {20, 80}, {80, 80}, {80, 40})
	contours_line(&c, {20, 40})
	contours_end(&c, true, false)

	s: Bool_Scratch
	defer bool_scratch_destroy(&s)
	budget := DEFAULT_BUDGET
	inputs := [2]Bool_Input{{0, 1, .Non_Zero}, {1, 1, .Non_Zero}}
	testing.expect_value(t, bool_run(&s, &c, inputs[:], .Difference, &budget), Bool_Error.None)
	testing.expect_value(t, len(s.out.contours), 2)
	// The hole must rejoin its monotone-split cubic into 1 cubic + 1 line = 2 segments.
	testing.expect_value(t, s.out.contours[1].segs, u32(2))

	budget = DEFAULT_BUDGET
	div_in := [1]Bool_Input{{1, 1, .Non_Zero}}
	testing.expect_value(t, bool_divide(&s, &c, div_in[:], &budget), Bool_Error.None)
	testing.expect_value(t, len(s.out.contours), 1)
	testing.expect_value(t, s.out.contours[0].segs, u32(2))
}

@(test)
test_bool_retracted_handles_near_copy :: proc(t: ^testing.T) {
	// A self-crossing contour with retracted handles and a copy a hair off:
	// a segment's zero tangent at its end says nothing about which side of it
	// the copy lies on. c2 zero: a quadratic; c1 too: a line.
	Seg :: struct {
		c1, c2, p: Vec2,
	}
	start := Vec2{51.840027, 71.527405}
	segs := [?]Seg {
		{start, {19.086546, 19.799244}, {52.370773, 35.846615}},
		{{16.676903, 1.8244147}, {15.529675, 88.24855}, {15.529675, 88.24855}},
		{{15.529675, 88.24855}, {10.467995, 96.507805}, {27.755207, 94.90796}},
		{{48.121365, 35.695435}, {}, {3.8274884, 70.45884}},
		{{75.35426, 41.24745}, {}, {28.96222, 32.759483}},
		{{}, {}, {48.366875, 28.211296}},
		{{3.490156, 86.07454}, {44.949425, 44.3155}, start},
	}
	c: Contours
	defer contours_destroy(&c)
	for d in ([2]Vec2{{}, {0.00021053688, 0.00037278642}}) {
		contours_begin(&c, start + d)
		for g in segs {
			switch {
			case g.c1 == {}:
				contours_line(&c, g.p + d)
			case g.c2 == {}:
				contours_quad(&c, g.c1 + d, g.p + d)
			case:
				contours_cubic(&c, g.c1 + d, g.c2 + d, g.p + d)
			}
		}
		contours_end(&c, true, false)
	}
	s: Bool_Scratch
	defer bool_scratch_destroy(&s)
	inputs := [2]Bool_Input{{0, 1, .Even_Odd}, {1, 1, .Even_Odd}}
	for want in ([2]struct {
			op:   Bool_Op,
			area: f64,
		}{{.Union, 1098.918}, {.Intersection, 1098.803}}) {
		budget := DEFAULT_BUDGET
		testing.expect_value(t, bool_run(&s, &c, inputs[:], want.op, &budget), Bool_Error.None)
		area: f64
		for i in 0 ..< len(s.out.contours) {
			area += contours_area(&s.out, i)
		}
		testing.expectf(t, abs(area - want.area) < 0.01, "%v: area %v, want %v", want.op, area, want.area)
	}
}

@(test)
test_merge_runs_bridging :: proc(t: ^testing.T) {
	a := Piece {
		p    = {{0, 0}, {0, 0}, {10, 0}, {10, 0}},
		line = true,
	}
	ks: Kernel_Scratch
	defer kernel_scratch_destroy(&ks)
	runs: [dynamic]Run
	defer delete(runs)
	for c in ([3]struct {
			leaves: [3]Run,
			want:   Run, // the last run
			count:  int,
		} {
			// One leaf bridges two runs.
			{{{0.0, 0.5, 0.0, 0.4, false}, {0.1, 0.5, 0.6, 1.0, false}, {0.5, 0.8, 0.3, 0.7, false}}, {0.0, 0.8, 0.0, 1.0, false}, 1},
			// It reaches a run other than the last.
			{{{0.0, 0.6, 0.0, 0.1, false}, {0.1, 0.5, 0.9, 1.0, false}, {0.55, 0.7, 0.05, 0.2, false}}, {0.0, 0.7, 0.0, 0.2, false}, 2},
			// Only what it merged into reaches the first.
			{{{0.0, 0.3, 0.0, 0.2, false}, {0.1, 0.5, 0.5, 0.7, false}, {0.4, 0.6, 0.1, 0.55, false}}, {0.0, 0.6, 0.0, 0.7, false}, 1},
		}) {
		clear(&ks.leaves)
		clear(&runs)
		for l in c.leaves {
			append(&ks.leaves, l)
		}
		merge_runs(&a, &a, 1e-3, &ks, &runs)
		testing.expect_value(t, len(runs), c.count)
		testing.expect_value(t, runs[len(runs) - 1], c.want)
	}
}

// bool_scratch_init binds every table, nested ones too, to its allocator,
// and booleans run in the scratch keep them there.
@(test)
test_bool_scratch_init :: proc(t: ^testing.T) {
	buf := make([]byte, 1 << 20)
	defer delete(buf)
	arena: mem.Arena
	mem.arena_init(&arena, buf)
	a := mem.arena_allocator(&arena)
	// Every dynamic array in the scratch, by its type's fields.
	bound :: proc(t: ^testing.T, p: rawptr, ti: ^runtime.Type_Info, a: runtime.Allocator, name: string) {
		#partial switch v in runtime.type_info_base(ti).variant {
		case ^runtime.Type_Info_Dynamic_Array:
			got := (^runtime.Raw_Dynamic_Array)(p).allocator
			testing.expectf(t, got.procedure == a.procedure && got.data == a.data, "%s", name)
		case ^runtime.Type_Info_Struct:
			for i in 0 ..< int(v.field_count) {
				bound(t, rawptr(uintptr(p) + v.offsets[i]), v.types[i], a, v.names[i])
			}
		}
	}
	s: Bool_Scratch
	bool_scratch_init(&s, a)
	bound(t, &s, type_info_of(Bool_Scratch), a, "Bool_Scratch")
	c: Contours
	contours_init(&c, a)
	for o in 0 ..< 2 {
		x := f32(o) * 5
		contours_begin(&c, {x, 0})
		contours_line(&c, {x + 10, 0})
		contours_line(&c, {x + 10, 10})
		contours_line(&c, {x, 10})
		contours_end(&c, true, false)
	}
	inputs := [2]Bool_Input{{0, 1, .Non_Zero}, {1, 1, .Non_Zero}}
	budget := DEFAULT_BUDGET
	testing.expect_value(t, bool_run(&s, &c, inputs[:], .Union, &budget), nil)
	testing.expect_value(t, len(s.out.contours), 1)
	budget = DEFAULT_BUDGET
	testing.expect_value(t, bool_divide(&s, &c, inputs[:], &budget), nil)
	testing.expect_value(t, len(s.faces), 3)
	bound(t, &s, type_info_of(Bool_Scratch), a, "Bool_Scratch")
	testing.expect(t, arena.offset > 0)
}
