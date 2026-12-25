# Checks

What `loomc check` and the editor warn about because the user of the app would notice it, each with a wrong and a right example. An ordinary compile doesn't run these checks.

[Work on every frame](#work-on-every-frame) · [Allow one place](#allow-one-place)

## Work on every frame

`This sort runs again on every step of the scroll`

A list is sorted, filtered, grouped or joined into text again on every step of a scroll or a gesture, or on every frame of `on tick`. The longer the list, the less of the frame is left for drawing: on a desktop PC, sorting 2,000 records or joining 2,000 names takes about 0.16 ms.

An expression is evaluated again when anything it reads changes. These change on every step:

- the slot of `ScrollView(offset: $y)`, and `x`, `y`, `fromBottom` and `fromTrailing` of the slot in a scroll view's `.geometry($g)`;
- a slot that `.onDrag`, `.onMagnify`, `.onRotate` or `.onScroll` sets from the movement, such as `drag = dx`;
- a slot that `on tick(dt)` sets from `dt`.

A `.animation`, a transition or `.keyframes` evaluates nothing while it runs.

### In a view

Wrong: the text reads `y`, so the whole expression, with the sort in it, runs on every step.

```loom
state orders = []
state y = 0

ScrollView(offset: $y) {
    Text("\(join(sortBy(orders, o => o.date), ", ")) \(round(y))")
}
```

Right: a `let` is evaluated again only when what it reads changes.

```loom
state orders = []
state y = 0

ScrollView(offset: $y) {
    let names = join(sortBy(orders, o => o.date), ", ")
    Text("\(names) \(round(y))")
}
```

If the work needs the position, but only in steps, put the step in the `let`:

```loom
state orders = []
state y = 0

ScrollView(offset: $y) {
    let page = floor(y / 400)
    Text("\(count(filter(orders, o => o.page == page)))")
}
```

### In an action

Wrong: `.onChange` of a scroll view runs on every step.

```loom
state orders = []
state seen = []
state y = 0

ScrollView(offset: $y) { Text("Orders") }
    .onChange { seen = filter(orders, o => o.top < y) }
```

Right: `.onChange(of:)` runs only when its value changes.

```loom
state orders = []
state seen = []
state y = 0

ScrollView(offset: $y) { Text("Orders") }
    .onChange(of: floor(y / 40)) { seen = filter(orders, o => o.top < y) }
```

### What isn't reported

- A list that the document holds itself (`["a", "b"]`, `range(12)`, `slice(items, 0, 50)`).
- A short text that changes with the position: `Text("\(round(y))")`. Formatting one number or one date isn't reported either, only `join` over a list.
- `filter(items, i => i.top > y)` in a view, whose result really is different on every step.
- Work under a condition that itself depends on the position, and in an action everything inside `if`, because it may run only once.
- Work in a timer, and work that a component of the host does.

## Allow one place

End the line with the name of the check and a reason. Without a reason the warning stays.

```loom
state steps = []
state y = 0

ScrollView(offset: $y) {
    Text("\(join(steps, ", ")) \(round(y))") // allow frame-work: a recipe has at most five steps
}
```
