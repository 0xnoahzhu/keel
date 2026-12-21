# Task T00: the development plan (no code yet)

Read `docs/dev/RULES.md` first, then `docs/README.md`, `docs/STATUS.md`, `docs/DECISIONS.md`, `design/docs/FEATURE-SPEC.md`, `design/docs/IB-INTERFACES.md`, `design/docs/HOURS-SPEC.md`, `design/docs/LOCK-SPEC.md`, `design/docs/LIQUID-GLASS-RULES.md`, and in `design/r13/`: `ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`, `TICKET.md`, `ALERTS.md`, `ALERT-CONDITIONS.md`, `PANEL.md`, `LOCK6-IB.md`. Skim the mockup's source under `design/kit/` (see `design/MANIFEST.md`) for behaviour the documents do not spell out.

For the IB part, also read IB's current public TWS API documentation on the web (reading only: no downloads, no sign-in, no agreements): the handshake and framing, server versions, which messages are sent as Protocol Buffers in the newest API, pacing limits. List the pages you read.

Write `docs/dev/PLAN.md`, under 400 lines:

1. **Architecture.** The Swift Package Manager targets, what each is for and what it depends on; the transport abstraction with a mock gateway for all tests; the concurrency model; what is stored on disk and where; how the AppKit interface will sit on top later.
2. **The IB client.** The messages Keel needs for its features (from `IB-INTERFACES.md`), in both directions; handshake, framing, server-version handling, classic and Protocol Buffers encoding; what must be confirmed against the official TWS API source before it is trusted.
3. **Milestones of the logic phase** (no interface, no Gateway). Each is one task of a few hours for a coding agent: goal, files, a sketch of the public interface, the tests (mock only), the command that shows it is done, what it depends on. Order them so that each builds only on accepted ones. Cover at least: the domain model; trading hours; order types, validation and the review sentence; the alert engine with its repeat rules; portfolio and account figures; watchlists and settings storage; lock and PIN; chart data and indicators; replay; the IB client in layers; a mock gateway that plays a trading day.
4. **Milestones of the AppKit phase**, as an outline only.
5. **Risks, and Questions for the owner.**

Write no code in this task. End with the report `docs/dev/reports/T00.md` (ten lines: what you read, what you could not find, your Questions).
