# petersen

Draw graph-theory figures with your mouse in the terminal and paste them into Typst as editable Fletcher code.

![Drawing a graph and pasting it into Typst](docs/demo.gif)

## Run

```sh
nix run github:sreyassabbani/petersen
```

With Rust, install using `cargo install --locked petersen`, then run `petersen`.

Use a terminal with Kitty graphics, such as Ghostty, Kitty, or Rex. Copy uses the system clipboard on macOS. On Linux, install `wl-clipboard` for Wayland or `xclip` for X11. On Windows, use a Kitty-compatible Linux terminal under WSLg with Windows interop enabled.

## Draw and paste

1. Click to add and connect vertices. Press Esc to lift the pen, or drag a vertex to move it. Double-click a vertex to label it.
2. Put [`graph.typ`](typst/graph.typ) next to your Typst file and add `#import "graph.typ": graph`.
3. Click **Copy** or press Ctrl+C, then paste the figure into your Typst file. Copy before quitting. Each launch starts with a blank canvas.

In the label field, type `Set $lambda$` to see **Set λ** on the canvas. Copy keeps `$lambda$` as editable Typst math. Inserts accept a single standard Greek name, such as `$alpha$`, `$Delta$`, or `$omega$`. Other dollar-delimited text stays literal. Clear the field to remove the label.

Run `typst compile typst/example.typ` from the repository to try a [complete example](typst/example.typ).
