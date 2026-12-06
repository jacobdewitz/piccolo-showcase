# Frontend

[Back to overview](../README.md)

Piccolo's users are production staff on shared shop-floor computers and tablets, sales reps, and office staff. Most of
the UI is server-rendered HTML enhanced with Hotwire. A few dense, highly interactive screens are Elm applications.

- [Hotwire: Turbo and Stimulus](#hotwire-turbo-and-stimulus)
- [Elm for the densest screens](#elm-for-the-densest-screens)
- [Bridging Action Cable into Elm](#bridging-action-cable-into-elm)
- [Where it's heading](#where-its-heading)

## Hotwire: Turbo and Stimulus

- **Turbo Frames** (20+) lazy-load show-page tabs, power the pop-up new and edit forms, and scope in-place updates.
- **Turbo Streams** return several DOM updates from one request. Editing one time-tracking cell replaces the row,
  the employee's clock status, break status, net time, and the supervisor grid row in a single response
  ([time tracking](../time-tracking/README.md#supervisor-approval)).
- **About 20 small Stimulus controllers**, loaded with importmap (no JavaScript build step):

| Controller | What it does |
|---|---|
| `bound-input` | Inline editing: per-type debounce, keepalive saves on navigation, Turbo Stream rendering, focus restoration ([details](../presenter-dsl/README.md#inline-editing-over-turbo-streams)) |
| `live-aggregate` | Recomputes table footers with a `MutationObserver` when rows are replaced by streams |
| `graph` | Redraws a chartkick chart over a new date range from the graph data API |
| `association-search`, `selection-search` | Type-ahead pickers for large associations |
| `dependent-result` | Updates one field based on another field's value |
| `nested-resource-subform` | Adds and removes nested form rows |
| `readable-previews` | Live duration previews while typing clock times |
| `tabs`, `collapsibles`, `modal`, `tooltip`, `confirm`, `copy-to-clipboard` | UI building blocks |

`live-aggregate` is a good example of keeping things simple: rows carry their raw values in data attributes, and
footers recompute from whatever rows are currently in the DOM, so the server never has to send totals separately.

```js
connect() {
    this._observer = new MutationObserver(this._debounceRecalc.bind(this));
    this._observer.observe(this.element, {childList: true, subtree: true});
}

_recalculate() {
    this._observer.disconnect();   // don't observe our own writes

    this.outputTargets.forEach((output) => {
        const attr = `data-aggregate-${output.dataset.source}`;
        let sum = 0;
        this.element.querySelectorAll(`[${attr}]`).forEach((el) => {
            const val = parseFloat(el.getAttribute(attr));
            if (!isNaN(val)) sum += val;
        });
        // ... divisor, precision, and label formatting ...
    });

    this._observer.observe(this.element, {childList: true, subtree: true});
}
```

## Elm for the densest screens

About 10,700 lines of Elm across 27 modules power the screens where staff work fastest and the state is most
complex:

- **Pick sheet** (about 1,400 lines): the packing and shipping board for a day. It shows orders to pack with per-recipe
  totals, processing notes, label and invoice status, mark-as-packed, batch QuickBooks invoicing, and a print layout.
- **Starting sheet** (about 1,700 lines): everything from one production day on one page, including batches, prep
  lots, and ingredient usages, with one-click batch creation per recipe and inline editing.
- **Packing and packing end sheets**: packing records per recipe and date.
- **Embedded form widgets**: order line items (with a per-order invoice button) and shipping boxes with default
  weights.

Elm's type system and "no runtime exceptions" guarantee paid off for these screens, which juggle dozens of
interdependent fields.

## Bridging Action Cable into Elm

Invoice results arrive asynchronously from Sidekiq ([QuickBooks pub/sub](../quickbooks-integration/README.md#real-time-results-with-pubsub-and-action-cable)).
The pick sheet opens an Action Cable socket, ignores pings and subscription confirmations, and forwards only real
broadcasts into an Elm **port**:

```js
socket.addEventListener("message", function(event) {
    // Only pass on broadcasts, not Action Cable's pings and confirmations. A broadcast comes in this form:
    //  { identifier: "...", message: { text: "Created in QuickBooks", level: "success", orders: ["Order#1 for ..."] } }
    const data = JSON.parse(event.data)
    if (data && data.message && data.message.text) {
        app.ports.messageReceiver.send(JSON.stringify(data.message));
    }
});
```

```elm
port messageReceiver : (String -> msg) -> Sub msg

subscriptions : Model -> Sub Msg
subscriptions _ =
  messageReceiver Recv
```

On the Elm side, the JSON is decoded into a typed `Notification` (text, level, and the list of affected orders) and
shown as a dismissible, persistent notification grouped by outcome. The inline `<script>` runs under the app's
nonce-based Content Security Policy.

## Where it's heading

Elm has been great for correctness, but it's a niche language, and it's a second front-end stack to maintain. New
interactive work goes into Rails-native pages (Turbo and Stimulus) so it can share the presenter layer and be tested
with the rest of the app. Screens are migrated as they need changes. If a future requirement outgrows Stimulus, I'd
reach for Svelte: like Elm it compiles away, but it has a much larger ecosystem.
