//! Place external labels in logical pixels, independent of pan and viewport.
use super::{label_sprite, sizes, HashMap, Hole, Layer, Rc, RefCell};
use crate::core::{Graph, QuadBezier, VertexStyle, COMPASS, LABEL_CAP, LABEL_REACH, UNIT_PT};
use resvg::usvg;

type Point = (f64, f64);
type Rect = (Point, Point);

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct PlacedLabel {
    pub(super) offset: Point,
    pub(super) bounds: Rect,
}

type Layout = Rc<HashMap<u64, PlacedLabel>>;

#[derive(PartialEq)]
enum Scope {
    All,
    Still(Vec<u64>),
    Moving(Vec<u64>),
}

struct CachedLayout {
    graph: Graph,
    scope: Scope,
    zoom: f64,
    fonts: usize,
    layout: Layout,
}

thread_local! {
    static LAST_LAYOUT: RefCell<Option<CachedLayout>> = const { RefCell::new(None) };
    static STILL_LAYOUT: RefCell<Option<CachedLayout>> = const { RefCell::new(None) };
}

pub(super) fn layout(
    graph: &Graph,
    zoom: f64,
    scale: Point,
    fonts: &usvg::Options,
    layer: &Layer,
) -> Layout {
    let scope = match layer {
        Layer::All => Scope::All,
        Layer::Still(omit) => Scope::Still(omit.vertices.clone()),
        Layer::Moving(omit) => {
            if omit.vertices.is_empty() {
                return Rc::default();
            }
            Scope::Moving(omit.vertices.clone())
        }
        Layer::Decor | Layer::Pen => return Rc::default(),
    };
    LAST_LAYOUT.with(|cache| {
        let font_id = fonts as *const _ as usize;
        let mut cache = cache.borrow_mut();
        if let Some(hit) = cache.as_ref().filter(|entry| {
            entry.scope == scope
                && entry.zoom == zoom
                && entry.fonts == font_id
                && entry.graph == *graph
        }) {
            return hit.layout.clone();
        }
        let layout = match &scope {
            Scope::All => Rc::new(place(graph, zoom, scale, fonts, &[], Layout::default())),
            Scope::Still(ids) => still_layout(graph, zoom, scale, fonts, ids),
            Scope::Moving(ids) => {
                let still = still_layout(graph, zoom, scale, fonts, ids);
                Rc::new(place(graph, zoom, scale, fonts, ids, still))
            }
        };
        *cache = Some(CachedLayout {
            graph: graph.clone(),
            scope,
            zoom,
            fonts: font_id,
            layout: layout.clone(),
        });
        layout
    })
}

/// The tiled layer must agree with the displayed frame about labels that stay
/// put. Compute those first, using only vertices and edges that stay put.
fn still_layout(
    graph: &Graph,
    zoom: f64,
    scale: Point,
    fonts: &usvg::Options,
    ids: &[u64],
) -> Layout {
    let mut still = graph.clone();
    still.vertices.retain(|v| !ids.contains(&v.id));
    still
        .edges
        .retain(|e| !ids.contains(&e.a) && !ids.contains(&e.b));
    STILL_LAYOUT.with(|cache| {
        let mut cache = cache.borrow_mut();
        let font_id = fonts as *const _ as usize;
        if let Some(hit) = cache
            .as_ref()
            .filter(|entry| entry.graph == still && entry.zoom == zoom && entry.fonts == font_id)
        {
            return hit.layout.clone();
        }
        let layout = Rc::new(place(&still, zoom, scale, fonts, &[], Layout::default()));
        *cache = Some(CachedLayout {
            graph: still,
            scope: Scope::All,
            zoom,
            fonts: font_id,
            layout: layout.clone(),
        });
        layout
    })
}

fn place(
    graph: &Graph,
    zoom: f64,
    scale: Point,
    fonts: &usvg::Options,
    moving: &[u64],
    still: Layout,
) -> HashMap<u64, PlacedLabel> {
    let mut placed = (*still).clone();
    if !graph
        .vertices
        .iter()
        .any(|v| v.style == VertexStyle::Dots && !v.label.is_empty())
    {
        return placed;
    }
    let size = sizes(zoom);
    let step = (4. * zoom / UNIT_PT).max(2.);
    let pad = (zoom / UNIT_PT).max(1.);
    let edge_pad = pad + size.stroke / 2.;
    let point = |v: &crate::core::Vertex| (v.x * zoom, -v.y * zoom);
    let at: HashMap<_, _> = graph.vertices.iter().map(|v| (v.id, point(v))).collect();
    let curves: Vec<_> = graph
        .edges
        .iter()
        .map(|e| (at[&e.a], at[&e.b], e.curve))
        .collect();
    let bounds: HashMap<_, _> = graph
        .vertices
        .iter()
        .filter(|v| v.style != VertexStyle::Circles && !v.label.is_empty())
        .filter_map(|v| {
            label_sprite(&v.label, size.font, scale, fonts)
                .bounds
                .map(|b| (v.id, b))
        })
        .collect();
    let mut occupied: Vec<_> = graph
        .vertices
        .iter()
        .map(|v| {
            let (x, y) = at[&v.id];
            match (v.style, bounds.get(&v.id)) {
                (VertexStyle::Plain, Some(&(l, t, r, b))) => {
                    ((x + l - 3., y + t - 3.), (x + r + 3., y + b + 3.))
                }
                (style, _) => {
                    let radius = if style == VertexStyle::Circles {
                        size.ring + size.stroke / 2.
                    } else {
                        size.dot
                    };
                    ((x - radius, y - radius), (x + radius, y + radius))
                }
            }
        })
        .collect();
    occupied.extend(still.values().map(|label| label.bounds));
    let preferences = graph.label_directions(LABEL_REACH, LABEL_CAP);
    for v in graph
        .vertices
        .iter()
        .filter(|v| v.style == VertexStyle::Dots && (moving.is_empty() || moving.contains(&v.id)))
    {
        let Some(&(l, t, r, b)) = bounds.get(&v.id) else {
            continue;
        };
        let (x, y) = at[&v.id];
        let preferred = preferences[&v.id];
        let candidate = |direction: usize, distance: f64| {
            let (dx, dy) = COMPASS[direction].1;
            let norm = dx.hypot(dy);
            let cx = dx / norm * distance + dx * (r - l) / 2. - (l + r) / 2.;
            let cy = -dy / norm * distance - dy * (b - t) / 2. - (t + b) / 2.;
            PlacedLabel {
                offset: (cx, cy),
                bounds: ((x + cx + l, y + cy + t), (x + cx + r, y + cy + b)),
            }
        };
        let gap = size.dot + step;
        let label = (0..=8)
            .find_map(|ring| {
                [0, 1, 7, 2, 6, 3, 5, 4].into_iter().find_map(|turn| {
                    let label = candidate((preferred + turn) % 8, gap + f64::from(ring) * step);
                    let ((l, t), (r, b)) = label.bounds;
                    let overlaps = occupied.iter().any(|&((ol, ot), (or, ob))| {
                        l < or + pad && r > ol - pad && t < ob + pad && b > ot - pad
                    });
                    let rect =
                        Hole::Rect((l - edge_pad, t - edge_pad), (r + edge_pad, b + edge_pad));
                    let hits_edge = curves.iter().any(|&(p, q, curve)| {
                        if curve == (0., 0.) {
                            rect.interval(p, q).is_some()
                        } else {
                            rect.intersects_curve(&QuadBezier::from_screen(p, q, curve))
                        }
                    });
                    (!overlaps && !hits_edge).then_some(label)
                })
            })
            .unwrap_or_else(|| {
                // A fully enclosed vertex still gets a clear label. Move beyond
                // the outermost obstruction along the preferred compass ray.
                let (dx, dy) = COMPASS[preferred].1;
                let reach = occupied
                    .iter()
                    .map(|&((l, t), (r, b))| match (dx, dy) {
                        (1., _) => r - x,
                        (-1., _) => x - l,
                        (_, 1.) => y - t,
                        _ => b - y,
                    })
                    .fold(gap, f64::max);
                candidate(preferred, (reach + step + edge_pad) * dx.hypot(dy))
            });
        occupied.push(label.bounds);
        placed.insert(v.id, label);
    }
    placed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dense_bipartite_labels_clear_dots_edges_and_each_other() {
        let mut graph = Graph::default();
        for x in [0., 2.] {
            for y in [0.5, 0., -0.5] {
                let id = graph.add_vertex(x, y);
                graph.vertex_mut(id).unwrap().label = format!("$lambda$ − {id}");
            }
        }
        for a in 1..=3 {
            for b in 4..=6 {
                graph.connect(a, b);
            }
        }
        let zoom = 20.;
        let dot = sizes(zoom).dot;
        let fonts = super::super::options();
        let result = layout(&graph, zoom, (1., 1.), fonts, &Layer::All);
        let point = |id| {
            let v = graph.vertex(id).unwrap();
            (v.x * zoom, -v.y * zoom)
        };
        assert_eq!(result.len(), 6);
        for (&id, label) in result.iter() {
            let (min, max) = label.bounds;
            let hole = Hole::Rect(min, max);
            for e in &graph.edges {
                assert!(hole.interval(point(e.a), point(e.b)).is_none());
            }
            for v in &graph.vertices {
                let (x, y) = point(v.id);
                assert!(x + dot < min.0 || x - dot > max.0 || y + dot < min.1 || y - dot > max.1);
            }
            for (&other, label) in result.iter().filter(|(other, _)| **other != id) {
                let (a, b) = label.bounds;
                assert!(
                    b.0 < min.0 || a.0 > max.0 || b.1 < min.1 || a.1 > max.1,
                    "{id} overlaps {other}"
                );
            }
        }
    }

    #[test]
    fn changing_a_tiled_label_keeps_still_labels_in_place() {
        let mut graph = Graph::default();
        let a = graph.add_vertex(0., 0.);
        let b = graph.add_vertex(1., 0.);
        let zoom = 24.;
        let fonts = super::super::options();
        let still = layout(
            &graph,
            zoom,
            (1., 1.),
            fonts,
            &Layer::Still(super::super::Omit {
                vertices: vec![b],
                edges: Vec::new(),
                cuts: Vec::new(),
            }),
        );
        graph.vertex_mut(b).unwrap().label = "a long label with $alpha$".into();
        let moving = layout(
            &graph,
            zoom,
            (1., 1.),
            fonts,
            &Layer::Moving(super::super::Omit {
                vertices: vec![b],
                edges: Vec::new(),
                cuts: Vec::new(),
            }),
        );
        assert_eq!(still[&a], moving[&a]);
        assert!(moving.contains_key(&b));
    }
}
