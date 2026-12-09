// Small undirected graph drawings. Coordinates increase rightward/upward.
#import "@preview/fletcher:0.5.8" as fletcher

#let _names(n) = {
  assert(type(n) == int and n > 0, message: "vertex count must be a positive integer")
  range(n).map(i => str(i + 1))
}

// Constructors return data, not rendered content. All names are strings.
#let complete(n) = {
  let vertices = _names(n)
  let edges = ()
  for i in range(n) {
    for j in range(i + 1, n) { edges.push((vertices.at(i), vertices.at(j))) }
  }
  (vertices: vertices, edges: edges)
}

#let path(n) = {
  let vertices = _names(n)
  (vertices: vertices, edges: range(n - 1).map(i => (vertices.at(i), vertices.at(i + 1))))
}

#let cycle(n) = {
  assert(type(n) == int and n >= 3, message: "a simple cycle needs at least three vertices")
  let result = path(n)
  result.edges.push((result.vertices.last(), result.vertices.first()))
  result
}

#let bipartite(m, n) = {
  let left = _names(m).map(v => "u" + v)
  let right = _names(n).map(v => "v" + v)
  let edges = ()
  let positions = (:)
  for (i, v) in left.enumerate() { positions.insert(v, (-1, (m - 1) / 2 - i)) }
  for (i, v) in right.enumerate() { positions.insert(v, (1, (n - 1) / 2 - i)) }
  for u in left { for v in right { edges.push((u, v)) } }
  (vertices: left + right, edges: edges, positions: positions)
}

#let _segment-distance(p, a, b) = {
  let (dx, dy) = (b.at(0) - a.at(0), b.at(1) - a.at(1))
  let length = dx * dx + dy * dy
  let t = if length == 0 { 0 } else {
    calc.clamp(((p.at(0) - a.at(0)) * dx + (p.at(1) - a.at(1)) * dy) / length, 0, 1)
  }
  calc.sqrt(calc.pow(p.at(0) - a.at(0) - t * dx, 2) + calc.pow(p.at(1) - a.at(1) - t * dy, 2))
}

#let _quad-ctrl(a, b, curve) = {
  let (dx, dy) = (b.at(0) - a.at(0), b.at(1) - a.at(1))
  let (u, v) = curve
  (
    (a.at(0) + b.at(0)) / 2 + 2 * (u * dx - v * dy),
    (a.at(1) + b.at(1)) / 2 + 2 * (u * dy + v * dx),
  )
}

#let _quad-eval(a, c, b, t) = {
  let u = 1 - t
  (
    u * u * a.at(0) + 2 * u * t * c.at(0) + t * t * b.at(0),
    u * u * a.at(1) + 2 * u * t * c.at(1) + t * t * b.at(1),
  )
}

#let _quad-sub(a, c, b, t0, t1) = {
  let (u0, u1) = (1 - t0, 1 - t1)
  let (w0, w1, w2) = (u0 * u1, u0 * t1 + t0 * u1, t0 * t1)
  (
    _quad-eval(a, c, b, t0),
    (
      w0 * a.at(0) + w1 * c.at(0) + w2 * b.at(0),
      w0 * a.at(1) + w1 * c.at(1) + w2 * b.at(1),
    ),
    _quad-eval(a, c, b, t1),
  )
}

#let _curve-distance(p, a, b, curve) = {
  if curve == (0, 0) { return _segment-distance(p, a, b) }
  let c = _quad-ctrl(a, b, curve)
  let best = 1e9
  let prev = a
  for i in range(1, 25) {
    let curr = _quad-eval(a, c, b, i / 24)
    best = calc.min(best, _segment-distance(p, prev, curr))
    prev = curr
  }
  best
}

// Preferred directions; petersen's src/core.rs mirrors this rule.
// 1. Each vertex tries eight compass spots at distance `reach`. Score: clearance
//    from every edge and other vertex (saturating at `cap`), plus a small bonus
//    for pointing away from the drawing's center.
// 2. Consistency: a label whose spot is fully clear (clearance >= reach) adopts
//    the n/s direction most used by its row, or e/w most used by its column.
#let _auto-directions(positions, curves, reach, cap, overrides, directions) = {
  let names = positions.keys()
  let center = (
    positions.values().map(p => p.at(0)).sum() / names.len(),
    positions.values().map(p => p.at(1)).sum() / names.len(),
  )
  let first = (:)
  let clear = (:)
  for name in names {
    let (x, y) = positions.at(name)
    let outward = (x - center.at(0), y - center.at(1))
    let outward-norm = calc.max(calc.sqrt(calc.pow(outward.at(0), 2) + calc.pow(outward.at(1), 2)), 1e-9)
    let best = none
    let best-score = -1e9
    let clearances = (:)
    for (key, d) in directions {
      let n = calc.sqrt(d.at(0) * d.at(0) + d.at(1) * d.at(1))
      let spot = (x + d.at(0) / n * reach, y + d.at(1) / n * reach)
      let c = cap
      for (a, b, curve) in curves { c = calc.min(c, _curve-distance(spot, positions.at(a), positions.at(b), curve)) }
      for (other, q) in positions {
        if other != name { c = calc.min(c, calc.sqrt(calc.pow(spot.at(0) - q.at(0), 2) + calc.pow(spot.at(1) - q.at(1), 2))) }
      }
      clearances.insert(key, c)
      let score = c / cap + 0.1 * (d.at(0) * outward.at(0) + d.at(1) * outward.at(1)) / n / outward-norm
      if score > best-score + 1e-9 {
        best = key
        best-score = score
      }
    }
    first.insert(name, overrides.at(name, default: best))
    clear.insert(name, clearances)
  }
  let result = (:)
  for name in names {
    let (x, y) = positions.at(name)
    let votes = (:)
    for (other, q) in positions {
      if other == name { continue }
      let d = first.at(other)
      if (calc.abs(q.at(1) - y) < 1e-9 and d in ("n", "s")) or (calc.abs(q.at(0) - x) < 1e-9 and d in ("e", "w")) {
        votes.insert(d, votes.at(d, default: 0) + 1)
      }
    }
    let current = first.at(name)
    let pick = current
    for (key, _) in directions {
      if clear.at(name).at(key) >= reach - 1e-9 and votes.at(key, default: 0) > votes.at(pick, default: 0) { pick = key }
    }
    result.insert(name, pick)
  }
  result
}

#let _bounds(p, half) = (p.zip(half).map(((x, r)) => x - r), p.zip(half).map(((x, r)) => x + r))

#let _overlaps(rect, other, pad) = (0, 1).all(i => (
  rect.first().at(i) < other.last().at(i) + pad and rect.last().at(i) > other.first().at(i) - pad
))

#let _crosses(rect, a, b, pad) = {
  let (lo, hi) = (0, 1)
  for i in (0, 1) {
    let start = a.at(i)
    let delta = b.at(i) - start
    let lower = rect.first().at(i) - pad
    let upper = rect.last().at(i) + pad
    if delta == 0 {
      if start <= lower or start >= upper { return false }
    } else {
      let (t0, t1) = ((lower - start) / delta, (upper - start) / delta)
      lo = calc.max(lo, calc.min(t0, t1))
      hi = calc.min(hi, calc.max(t0, t1))
    }
  }
  lo < hi
}

#let _crosses-curve(rect, a, b, curve, pad) = {
  if curve == (0, 0) { return _crosses(rect, a, b, pad) }
  let c = _quad-ctrl(a, b, curve)
  let prev = a
  for i in range(1, 25) {
    let curr = _quad-eval(a, c, b, i / 24)
    if _crosses(rect, prev, curr, pad) { return true }
    prev = curr
  }
  false
}

#let _hole-contains(hole, p) = {
  if hole.kind == "circle" {
    calc.sqrt(calc.pow(p.at(0) - hole.center.at(0), 2) + calc.pow(p.at(1) - hole.center.at(1), 2)) < hole.r
  } else {
    p.at(0) > hole.min.at(0) and p.at(0) < hole.max.at(0) and p.at(1) > hole.min.at(1) and p.at(1) < hole.max.at(1)
  }
}

#let _hole-interval(hole, p, q) = {
  let d = (q.at(0) - p.at(0), q.at(1) - p.at(1))
  let (lo, hi) = if hole.kind == "circle" {
    let f = (p.at(0) - hole.center.at(0), p.at(1) - hole.center.at(1))
    let a = d.at(0) * d.at(0) + d.at(1) * d.at(1)
    let b = f.at(0) * d.at(0) + f.at(1) * d.at(1)
    let disc = b * b - a * (f.at(0) * f.at(0) + f.at(1) * f.at(1) - hole.r * hole.r)
    if a == 0 or disc <= 0 { return none }
    let root = calc.sqrt(disc)
    ((-b - root) / a, (-b + root) / a)
  } else {
    let (lo, hi) = (-1e12, 1e12)
    for (start, delta, a, b) in ((p.at(0), d.at(0), hole.min.at(0), hole.max.at(0)), (p.at(1), d.at(1), hole.min.at(1), hole.max.at(1))) {
      if delta == 0 {
        if start <= a or start >= b { return none }
      } else {
        let (t0, t1) = ((a - start) / delta, (b - start) / delta)
        lo = calc.max(lo, calc.min(t0, t1))
        hi = calc.min(hi, calc.max(t0, t1))
      }
    }
    (lo, hi)
  }
  let (lo, hi) = (calc.max(lo, 0), calc.min(hi, 1))
  if lo < hi { (lo, hi) } else { none }
}

#let _visible-curve-pieces(a, c, b, holes) = {
  if holes.len() == 0 { return ((0, 1),) }
  let cuts = ()
  let steps = 48
  let refine(hole, out-t, in-t) = {
    for _ in range(8) {
      let mid = 0.5 * (out-t + in-t)
      if _hole-contains(hole, _quad-eval(a, c, b, mid)) { in-t = mid } else { out-t = mid }
    }
    0.5 * (out-t + in-t)
  }
  for hole in holes {
    let prev = a
    for i in range(1, steps + 1) {
      let t0 = (i - 1) / steps
      let t1 = i / steps
      let curr = _quad-eval(a, c, b, t1)
      let iv = _hole-interval(hole, prev, curr)
      if iv != none {
        let (l0, l1) = iv
        let dt = t1 - t0
        let s0 = if l0 > 0 and not _hole-contains(hole, prev) {
          let mid = t0 + 0.5 * (l0 + l1) * dt
          if _hole-contains(hole, _quad-eval(a, c, b, mid)) { refine(hole, t0, mid) } else { t0 + l0 * dt }
        } else { t0 + l0 * dt }
        let s1 = if l1 < 1 and not _hole-contains(hole, curr) {
          let mid = t0 + 0.5 * (l0 + l1) * dt
          if _hole-contains(hole, _quad-eval(a, c, b, mid)) { refine(hole, t1, mid) } else { t0 + l1 * dt }
        } else { t0 + l1 * dt }
        if s0 < s1 { cuts.push((s0, s1)) }
      }
      prev = curr
    }
  }
  cuts = cuts.sorted(key: pair => pair.at(0))
  let pieces = ()
  let start = 0
  for (lo, hi) in cuts {
    if lo > start { pieces.push((start, lo)) }
    start = calc.max(start, hi)
  }
  if start < 1 { pieces.push((start, 1)) }
  pieces
}

// Work in points so the clearance uses the actual label dimensions. Try
// nearby compass positions first, then move out in steps if they are blocked.
#let _label-offsets(points, segments, marks, external, preferred, overrides, directions, gap, stroke) = {
  let occupied = marks
  let offsets = (:)
  let compass = directions.keys()
  let pad = 1
  let edge-pad = pad + stroke / 2
  // Reserve explicit directions first so automatic labels yield to them.
  for name in overrides.keys().filter(v => v in external) + external.keys().filter(v => v not in overrides) {
    let p = points.at(name)
    let half = external.at(name)
    let direction = overrides.at(name, default: preferred.at(name, default: "n"))
    let index = compass.position(key => key == direction)
    let turns = if name in overrides { (0,) } else { (0, 1, 7, 2, 6, 3, 5, 4) }
    let candidate(d, distance) = {
      let n = calc.sqrt(d.map(x => x * x).sum())
      let offset = d.zip(half).map(((x, r)) => x * (distance / n + r))
      (offset, _bounds(p.zip(offset).map(((x, delta)) => x + delta), half))
    }
    let pick = none
    for ring in range(9) {
      for turn in turns {
        let d = directions.at(compass.at(calc.rem(index + turn, 8)))
        let (offset, rect) = candidate(d, gap + 4 * ring)
        if not occupied.any(other => _overlaps(rect, other, pad)) and not segments.any(((a, b, curve)) => _crosses-curve(rect, a, b, curve, edge-pad)) {
          pick = (offset, rect)
          break
        }
      }
      if pick != none { break }
    }
    if pick == none {
      let d = directions.at(direction)
      let i = if d.first() == 0 { 1 } else { 0 }
      let sign = d.at(i)
      let reach = calc.max(gap, ..occupied.map(rect => sign * (rect.at(if sign > 0 { 1 } else { 0 }).at(i) - p.at(i))))
      pick = candidate(d, (reach + 4 + edge-pad) * calc.sqrt(d.map(x => x * x).sum()))
    }
    occupied.push(pick.last())
    offsets.insert(name, pick.first().map(x => x * 1pt))
  }
  offsets
}

// Labels and positions are keyed by vertex name; labels may be Typst content.
// Repeated undirected edges are drawn once. Loops require a separate renderer.
#let graph(
  ..args,
  data: none,
  vertices: (:),
  paths: (),
  edges: (),
  positions: (:),
  layout: "circle",
  labels: auto,
  label-directions: (:),
  style: "dots",
  vertex-styles: (:),
  color: auto,
  unit: 12mm,
  radius: 1.8pt,
  circle-radius: 10pt,
  thickness: 0.7pt,
  label-gap: 4pt,
) = context {
  assert(args.pos().len() <= 1 and args.named().len() == 0, message: "graph accepts one graph data argument")
  assert(args.pos().len() == 0 or data == none, message: "provide graph data only once")
  let data = args.pos().at(0, default: data)
  let edges = edges
  let positions = positions
  // Compact editor IR: id: (x, y, label[, style]). Keep identity separate
  // from visible labels; labels can be literal text or Typst/math content.
  assert(type(vertices) == dictionary, message: "vertices must be a dictionary of id: (x, y, label[, style]) rows")
  let specs = vertices
  let titles = (:)
  let styles = (:)
  for (name, row) in specs {
    assert(type(row) == array and row.len() in (3, 4), message: "each vertex row must be (x, y, label) or (x, y, label, style)")
    assert(name not in positions, message: "provide each vertex position only once")
    positions.insert(name, (row.at(0), row.at(1)))
    titles.insert(name, row.at(2))
    if row.len() == 4 { styles.insert(name, row.at(3)) }
  }
  let labels = if labels == auto { if specs.len() > 0 { titles } else { auto } }
    else if type(labels) == dictionary { titles + labels } else { labels }
  let vertex-styles = styles + vertex-styles
  assert(style in ("dots", "circles", "plain"), message: "style must be dots, circles, or plain")
  assert(layout in ("circle", "square", "line"), message: "layout must be circle, square, or line")
  assert(unit > 0pt and radius > 0pt and circle-radius > 0pt, message: "graph sizes must be positive")
  let ink = if color == auto { text.fill } else { color }
  let vertices = ()
  if data != none {
    vertices = data.vertices
    edges = data.edges + edges
    positions = data.at("positions", default: (:)) + positions
  }
  for route in paths {
    let names = if type(route) == str { route.split().filter(v => v != "") } else { route }
    assert(names.len() >= 2, message: "each path needs at least two vertex names")
    vertices += names
    for i in range(names.len() - 1) { edges.push((names.at(i), names.at(i + 1))) }
  }
  vertices += positions.keys()
  for spec in edges {
    assert(type(spec) == array and spec.len() in (2, 3), message: "edges must be (a, b) or (a, b, curve)")
    vertices += spec.slice(0, 2)
  }
  vertices = vertices.dedup()
  assert(vertices.len() > 0, message: "graph needs at least one vertex")
  assert(vertices.all(v => type(v) == str and v != ""), message: "vertex names must be nonempty strings")
  for mapping in (label-directions, vertex-styles, if type(labels) == dictionary { labels } else { (:) }) {
    assert(mapping.keys().all(v => v in vertices), message: "label options reference an unknown vertex")
  }
  assert(vertex-styles.values().all(s => s in ("dots", "circles", "plain")), message: "vertex styles must be dots, circles, or plain")
  let pairs = ()
  let arcs = ()
  let beziers = ()
  for spec in edges {
    let (a, b) = (spec.at(0), spec.at(1))
    assert(a != b, message: "self-loops are not supported")
    if spec.len() == 2 {
      let key = (a, b).sorted()
      if key not in pairs { pairs.push(key) }
    } else {
      let curve = spec.at(2)
      if type(curve) == angle {
        if curve == 0deg {
          let key = (a, b).sorted()
          if key not in pairs { pairs.push(key) }
        } else {
          arcs.push((a, b, curve))
        }
      } else {
        let uv = if type(curve) in (int, float) { (0, curve) } else {
          assert(type(curve) == array and curve.len() == 2 and curve.all(x => type(x) in (int, float)), message: "edge curve must be a number, (u, v) pair, or angle")
          (curve.at(0), curve.at(1))
        }
        if uv.at(0) == 0 and uv.at(1) == 0 {
          let key = (a, b).sorted()
          if key not in pairs { pairs.push(key) }
        } else {
          beziers.push((a, b, uv))
        }
      }
    }
  }
  // Partial manual layouts are usually a mistake; never silently invent positions.
  if positions.len() > 0 {
    assert(vertices.all(v => v in positions), message: "provide positions for every vertex, or omit positions")
  } else {
    if layout == "square" {
      assert(vertices.len() == 4, message: "square layout needs exactly four vertices")
    }
    for (i, name) in vertices.enumerate() {
      let p = if layout == "square" {
        ((-1, 1), (1, 1), (1, -1), (-1, -1)).at(i)
      } else if layout == "line" {
        (i - (vertices.len() - 1) / 2, 0)
      } else {
        let angle = 90deg - i * 360deg / vertices.len()
        (1.5 * calc.cos(angle), 1.5 * calc.sin(angle))
      }
      positions.insert(name, p)
    }
  }
  for p in positions.values() {
    assert(type(p) == array and p.len() == 2 and p.all(x => type(x) in (int, float)), message: "positions must be numeric (x, y) pairs")
  }
  assert(positions.values().dedup().len() == positions.len(), message: "vertices cannot occupy the same position")
  let center-y = positions.values().map(p => p.at(1)).sum() / vertices.len()
  let horizontal = positions.values().all(p => calc.abs(p.at(1) - center-y) < 0.001)
  for d in label-directions.values() {
    assert(d in ("n", "ne", "e", "se", "s", "sw", "w", "nw"), message: "label direction must be n, ne, e, se, s, sw, w, or nw")
  }
  let directions = (n: (0, 1), ne: (1, 1), e: (1, 0), se: (1, -1), s: (0, -1), sw: (-1, -1), w: (-1, 0), nw: (-1, 1))
  let titles = (:)
  let styles = (:)
  let marks = ()
  let external = (:)
  let points = (:)
  let pt(length) = length.to-absolute() / 1pt
  for name in vertices {
    let p = positions.at(name).map(x => x * pt(unit))
    points.insert(name, p)
    let title = if labels == false { [] } else if type(labels) == dictionary {
      labels.at(name, default: math.equation(name))
    } else { math.equation(name) }
    let kind = vertex-styles.at(name, default: style)
    // A plain vertex with no visible content is still drawn as a dot.
    let kind = if kind == "plain" and title == [] { "dots" } else { kind }
    titles.insert(name, title)
    styles.insert(name, kind)
    let (width, height) = if title == [] or kind == "circles" {
      (0, 0)
    } else {
      let size = measure(box(title))
      (pt(size.width), pt(size.height))
    }
    let half = if kind == "plain" {
      // Fletcher chooses a circular outline for nearly square content.
      if width > 0 and height > 0 and calc.max(width / height, height / width) < 1.5 {
        let r = calc.sqrt(width * width + height * height) / 2 + 3
        (r, r)
      } else { (width / 2 + 3, height / 2 + 3) }
    } else {
      let r = if kind == "circles" { pt(circle-radius) + pt(thickness) / 2 } else { pt(radius) }
      (r, r)
    }
    marks.push(_bounds(p, half))
    if kind == "dots" and (width > 0 or height > 0) { external.insert(name, (width / 2, height / 2)) }
  }
  let curve-specs = pairs.map(((a, b)) => (a, b, (0, 0))) + beziers
  let offsets = if external.len() == 0 { (:) } else {
    let preferred = if horizontal { (:) }
      else { _auto-directions(positions, curve-specs, pt(radius + 7pt) / pt(unit), 11 / pt(unit), label-directions, directions) }
    _label-offsets(points, curve-specs.map(((a, b, curve)) => (points.at(a), points.at(b), curve)), marks, external,
      preferred, label-directions, directions, pt(radius + label-gap), pt(thickness))
  }
  let hole-specs = vertices.filter(v => styles.at(v) != "dots").map(name => {
    let kind = styles.at(name)
    if kind == "circles" {
      (name: name, kind: "circle", r: pt(circle-radius))
    } else {
      let size = measure(box(titles.at(name)))
      (name: name, kind: "rect", half: (pt(size.width) / 2 + 3, pt(size.height) / 2 + 3))
    }
  })
  let custom-render = if beziers.len() == 0 { auto } else {
    (grid, nodes, edges, options) => fletcher.cetz.canvas({
      let pos-by-name = (:)
      for node in nodes {
        if node.name != none {
          pos-by-name.insert(str(node.name), (pt(node.pos.xyz.at(0)), pt(node.pos.xyz.at(1))))
        }
      }
      let holes = hole-specs.map(spec => {
        let p = pos-by-name.at(spec.name)
        if spec.kind == "circle" {
          (kind: "circle", center: p, r: spec.r)
        } else {
          (kind: "rect", min: (p.at(0) - spec.half.at(0), p.at(1) - spec.half.at(1)), max: (p.at(0) + spec.half.at(0), p.at(1) + spec.half.at(1)))
        }
      })
      for (a, b, uv) in beziers {
        let pa = pos-by-name.at(a)
        let pb = pos-by-name.at(b)
        let c = _quad-ctrl(pa, pb, uv)
        for (t0, t1) in _visible-curve-pieces(pa, c, pb, holes) {
          let (s0, s1, s2) = _quad-sub(pa, c, pb, t0, t1)
          fletcher.cetz.draw.bezier(
            (s0.at(0) * 1pt, s0.at(1) * 1pt),
            (s2.at(0) * 1pt, s2.at(1) * 1pt),
            (s1.at(0) * 1pt, s1.at(1) * 1pt),
            stroke: (paint: ink, thickness: thickness, cap: "round"),
          )
        }
      }
      fletcher.draw-diagram(grid, nodes, edges, debug: options.debug)
    })
  }
  text(fill: ink, fletcher.diagram(
    axes: (ltr, btt), cell-size: unit, spacing: 0pt,
    node-inset: 0pt, edge-stroke: thickness + ink,
    ..if custom-render != auto { (render: custom-render) },
    {
      for name in vertices {
        let p = positions.at(name)
        let style = styles.at(name)
        let title = titles.at(name)
        fletcher.node(
          p, if style == "dots" { [] } else { title },
          name: label(name),
          radius: if style == "circles" { circle-radius } else if style == "dots" { radius } else { auto },
          inset: if style == "dots" { 0pt } else { 3pt },
          fill: if style == "dots" { ink } else { none },
          stroke: if style == "circles" { thickness + ink } else { none },
        )
        if name in offsets {
          fletcher.node(
            (rel: offsets.at(name), to: label(name)),
            title, stroke: none, fill: none, inset: 0pt, snap: false,
          )
        }
      }
      for (a, b) in pairs { fletcher.edge(label(a), label(b)) }
      for (a, b, bend) in arcs { fletcher.edge(label(a), label(b), bend: bend) }
    },
  ))
}
