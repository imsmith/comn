# Comn.Events.Telemetry — Design

**Date:** 2026-12-17
**Status:** Implemented (2026-12-17; plan `docs/superpowers/plans/2026-12-17-events-telemetry.md`)
**Repo:** `comn`
**Out of scope:** any change to `Comn.Events.EventStruct`,
`Comn.Errors.ErrorStruct`, `Comn.Contexts.ContextStruct`, `Comn.Errors`, or
the `Comn.Error` protocol; any OpenTelemetry dependency or mapping.

## Problem

Comn events can reach Registry, NATS, and the Repo shapes, but not
`:telemetry`, which is where the BEAM ecosystem's observability tooling
(including the OpenTelemetry bridge) attaches. A host app that wants Comn
activity in its telemetry pipeline has to write the glue itself.

## Decision

One more `Comn.Events` backend, `Comn.Events.Telemetry`, beside Registry
and NATS. It emits the `EventStruct` as `:telemetry` metadata, whole and
untouched. It is the first adapter to declare `@behaviour Comn.Events`.

- `broadcast/1` is `:telemetry.execute([:comn, :event], %{system_time:
  System.system_time()}, event)`. The event is the metadata. `data` is
  opaque: the backend reads no field of it, unwraps nothing, and treats no
  payload type specially. No ids are generated.
- `subscribe/2` attaches a telemetry handler keyed on the caller's pid and
  topic that forwards matching events to that pid as `{:event, topic,
  event}`, the Registry adapter's delivery shape. `unsubscribe/2` detaches
  it. A subscriber that dies has its handlers detached.
- `start_link/1` starts a small named GenServer whose only job is to own
  the subscriber monitors. `broadcast/1` never touches it.
- `{:telemetry, "~> 1.3"}` becomes an explicit dependency. It is already in
  the tree through `req`.
- Started by `Comn.Supervisor` like the Registry adapter.

## Follow-on, not here

`opentelemetry_telemetry` as an optional dependency with a separate handler
module attached to `[:comn, :event]`. The backend stays ignorant of it. The
identifier mapping agreed for that handler: `event.correlation_id` is the
OTel trace id, `event.id` is the span id, no parent. It reads only ids the
event already carries.

## Semantics the backend must preserve

The five query handles on an event are `source`/`zone`, `topic`,
`correlation_id`, `type`, and (for an error payload) `data.trace_id`. A
telemetry handler downstream sees all of them because it sees the struct.
Nothing in this backend may rename, flatten, or drop a field.
