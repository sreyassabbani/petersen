#import "graph.typ": graph

#set page(width: auto, height: auto, margin: 8mm)

#graph(
  vertices: (
    v1: (0, 2, [1]),
    v2: (2, 0, [2]),
    v3: (-2, 0, [3]),
    v4: (0, -2, [4]),
  ),
  edges: (
    ("v1", "v2"),
    ("v1", "v3"),
    ("v2", "v3"),
    ("v2", "v4"),
    ("v3", "v4"),
  ),
  style: "circles",
)
