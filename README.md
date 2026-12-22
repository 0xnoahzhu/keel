# Keel

Keel is a native macOS app for trading US stocks, ETFs and their options through Interactive Brokers' IB Gateway. It is written in Swift with AppKit, for macOS 27, and uses no third-party packages.

**It is under development.** The pages are built one after the other on simulated data. Nothing connects to a real Gateway yet: the IB client is Keel's own code and is tested against a mock gateway in this repository.

## What it does

- **Portfolio:** account figures, positions, working orders and fills on the first page.
- **Trade:** the chart with watchlists beside it; a position, an order or an alert is a line on the chart.
- **Charts:** up to sixteen charts in one window, or popped out into windows of their own.
- **Orders:** one large order window for the order types IB offers for stocks and options, and a review before anything is sent.
- **Options:** the option chain and a strategy builder with its payoff chart.
- **Preview:** Space shows a preview of the selected row, as Quick Look does in Finder.
- **Alerts, replay of past days, a lock screen,** and seven languages.

## Build and test

It needs macOS 27 and Swift 6.4.

```bash
swift build
swift test
zsh docs/dev/accept.sh
```

`accept.sh` checks the rules that a compiler cannot check. `scripts/snapshot.sh <folder>` draws every screen of the app into pictures without opening a window, and `scripts/make-app.sh` packs the app.

## Where things are

| Folder | Content |
|---|---|
| `Sources/KeelDomain` | the market model: contracts, trading hours, orders, charts, option math, alerts |
| `Sources/KeelSimulate` | the simulated broker and its market |
| `Sources/KeelStorage` | files, settings and the lock |
| `Sources/KeelCore` | the view models and the texts in all languages |
| `Sources/KeelUI` | controls, tables and the chart |
| `Sources/KeelApp` | the windows and pages |
| `Sources/KeelWire`, `Sources/KeelMock` | IB's wire protocol, and the mock gateway it is tested against |
| `docs/` | the project record; start with [docs/STATUS.md](docs/STATUS.md) and [docs/README.md](docs/README.md) |
| `docs/dev/` | how the code is written and checked |
| `design/` | the specifications, the research and the approved mockup |

The three specifications to know first: [the features](design/docs/FEATURE-SPEC.md), [the trading hours](design/docs/HOURS-SPEC.md) and [IB's interfaces](design/docs/IB-INTERFACES.md).
