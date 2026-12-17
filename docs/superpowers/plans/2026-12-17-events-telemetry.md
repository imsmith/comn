# Comn.Events.Telemetry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `Comn.Events` backend that emits every `EventStruct` as `:telemetry` metadata, whole and untouched, and lets processes subscribe by topic.

**Architecture:** One module, `Comn.Events.Telemetry`. `broadcast/1` is a direct `:telemetry.execute/3` call with the struct as metadata. A small named GenServer owns subscriber monitors so handlers attached for a dead process are detached. Started by `Comn.Supervisor`.

**Tech Stack:** Elixir 1.20, `:telemetry` 1.4 (already locked), GenServer.

**Spec:** `docs/superpowers/specs/2026-12-17-events-telemetry-design.md`

## Global Constraints

- The backend reads no field of `event.data`, unwraps nothing, and treats no payload type specially.
- The backend generates no ids.
- Telemetry event name is exactly `[:comn, :event]`.
- Measurements are exactly `%{system_time: System.system_time()}`.
- Delivery shape to subscribers is `{:event, topic, event}`, matching `Comn.Events.Registry`.
- No change to `EventStruct`, `ErrorStruct`, `ContextStruct`, `Comn.Errors`, `Comn.Error`.
- `mix credo --strict` stays green. Tests are code: no exclusions.
- Markdown edits are lint-clean (language tag on every fence, blank lines around fences and lists).

## Review Focus

- `broadcast/1` with a term that is not an `EventStruct`: must raise `FunctionClauseError`, never emit. Test in Task 1.
- `subscribe/2` called twice for the same topic by the same process: second call returns `:ok` and the event is delivered once. Test in Task 2.
- `unsubscribe/2` for a topic never subscribed: returns `:ok`. Test in Task 2.
- A subscriber process exits: its handlers are gone from `:telemetry.list_handlers([:comn, :event])`. Test in Task 2.
- An `ErrorStruct` as `data` arrives at a raw telemetry handler identical, by `==`, to what was broadcast. Test in Task 1.

---

### Task 1: Dependency and `broadcast/1`

**Files:**
- Modify: `mix.exs:129-150` (deps list)
- Create: `lib/comn/events/telemetry.ex`
- Test: `test/events_telemetry_test.exs`

**Interfaces:**
- Produces: `Comn.Events.Telemetry.event_name/0 :: [atom()]` returning `[:comn, :event]`; `Comn.Events.Telemetry.broadcast(EventStruct.t()) :: :ok`.

- [ ] **Step 1: Add the dependency**

In `mix.exs` deps, after `{:req, "~> 0.5"}`, add `{:telemetry, "~> 1.3"}`. Run `mix deps.get`. Expected: lock unchanged except for no new entries (telemetry 1.4.3 already present).

- [ ] **Step 2: Write the failing tests**

```elixir
defmodule Comn.Events.TelemetryTest do
  use ExUnit.Case, async: true

  alias Comn.Errors.ErrorStruct
  alias Comn.Events.EventStruct
  alias Comn.Events.Telemetry

  defp attach_raw(test_pid) do
    id = {__MODULE__, test_pid, make_ref()}

    :telemetry.attach(id, Telemetry.event_name(), &__MODULE__.raw_handler/4, test_pid)

    on_exit(fn -> :telemetry.detach(id) end)
  end

  def raw_handler(name, measurements, metadata, test_pid) do
    send(test_pid, {:raw, name, measurements, metadata})
  end

  describe "broadcast/1" do
    test "emits [:comn, :event] with the whole struct as metadata" do
      attach_raw(self())
      event = EventStruct.new(:test, "telemetry.t1.#{System.unique_integer()}", %{n: 1})

      assert :ok = Telemetry.broadcast(event)
      assert_receive {:raw, [:comn, :event], %{system_time: t}, ^event}
      assert is_integer(t)
    end

    test "an ErrorStruct payload arrives untouched" do
      attach_raw(self())
      err = ErrorStruct.new("network", nil, "down")
      event = EventStruct.new(:error, "telemetry.t2.#{System.unique_integer()}", err)

      Telemetry.broadcast(event)
      assert_receive {:raw, _, _, %EventStruct{data: ^err} = got}
      assert got == event
    end

    test "rejects a non-EventStruct" do
      assert_raise FunctionClauseError, fn -> Telemetry.broadcast(%{topic: "x"}) end
    end
  end
end
```

- [ ] **Step 3: Run to verify failure**

Run: `mix test test/events_telemetry_test.exs`
Expected: FAIL, `Comn.Events.Telemetry` undefined.

- [ ] **Step 4: Implement the module skeleton**

`lib/comn/events/telemetry.ex`:

- `@behaviour Comn.Events`, `@behaviour Comn`.
- `@event [:comn, :event]`; `def event_name, do: @event`.
- `@impl Comn.Events def broadcast(%EventStruct{} = event)`: `:telemetry.execute(@event, %{system_time: System.system_time()}, event)` then `:ok`.
- Stub the other three `Comn.Events` callbacks and the four `Comn` callbacks so the module compiles without behaviour warnings; Tasks 2 and 3 fill them. Stubs for `start_link/1`, `subscribe/2`, `unsubscribe/2` may return `{:error, :not_implemented}` for now.
- Moduledoc: one paragraph saying the struct is the metadata, `data` is opaque, no ids are made. Include this doctest:

```elixir
iex> Comn.Events.Telemetry.event_name()
[:comn, :event]
```

- [ ] **Step 5: Run to verify pass**

Run: `mix test test/events_telemetry_test.exs`
Expected: 3 tests, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add mix.exs mix.lock lib/comn/events/telemetry.ex test/events_telemetry_test.exs
git commit -m "feat(events): Comn.Events.Telemetry broadcast — EventStruct as :telemetry metadata"
```

---

### Task 2: Subscriptions and supervision

**Files:**
- Modify: `lib/comn/events/telemetry.ex`
- Modify: `lib/comn/supervisor.ex:37-44` (children) and its moduledoc list
- Test: `test/events_telemetry_test.exs`

**Interfaces:**
- Consumes: `event_name/0`, `broadcast/1` from Task 1.
- Produces: `start_link(keyword()) :: GenServer.on_start()`; `subscribe(String.t(), keyword()) :: :ok`; `unsubscribe(String.t(), keyword()) :: :ok`; `handle_event([atom()], map(), EventStruct.t(), map()) :: :ok` (public, the telemetry handler function). `opts` accept `:name` (default `Comn.Events.Telemetry`), same as NATS.

- [ ] **Step 1: Write the failing tests**

Append inside the test module:

```elixir
  describe "subscribe/2 and unsubscribe/2" do
    setup do
      %{topic: "telemetry.sub.#{System.unique_integer([:positive])}"}
    end

    test "delivers {:event, topic, event} for the subscribed topic only", %{topic: topic} do
      assert :ok = Telemetry.subscribe(topic)
      on_exit(fn -> Telemetry.unsubscribe(topic) end)

      hit = EventStruct.new(:test, topic, %{})
      miss = EventStruct.new(:test, topic <> ".other", %{})
      Telemetry.broadcast(miss)
      Telemetry.broadcast(hit)

      assert_receive {:event, ^topic, ^hit}
      refute_received {:event, _, ^miss}
    end

    test "subscribing twice delivers once", %{topic: topic} do
      assert :ok = Telemetry.subscribe(topic)
      assert :ok = Telemetry.subscribe(topic)
      on_exit(fn -> Telemetry.unsubscribe(topic) end)

      event = EventStruct.new(:test, topic, %{})
      Telemetry.broadcast(event)

      assert_receive {:event, ^topic, ^event}
      refute_received {:event, ^topic, ^event}
    end

    test "unsubscribe stops delivery and is idempotent", %{topic: topic} do
      :ok = Telemetry.subscribe(topic)
      assert :ok = Telemetry.unsubscribe(topic)
      assert :ok = Telemetry.unsubscribe(topic)

      Telemetry.broadcast(EventStruct.new(:test, topic, %{}))
      refute_receive {:event, ^topic, _}
    end

    test "a dead subscriber's handler is detached", %{topic: topic} do
      parent = self()

      pid =
        spawn(fn ->
          :ok = Telemetry.subscribe(topic)
          send(parent, :subscribed)
          receive do: (:stop -> :ok)
        end)

      assert_receive :subscribed
      assert handler_for?(pid)

      ref = Process.monitor(pid)
      send(pid, :stop)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}

      # the GenServer processes the DOWN asynchronously
      assert eventually(fn -> not handler_for?(pid) end)
    end

    defp handler_for?(pid) do
      Enum.any?(:telemetry.list_handlers(Telemetry.event_name()), fn
        %{id: {Telemetry, ^pid, _}} -> true
        _ -> false
      end)
    end

    defp eventually(fun, tries \\ 50)
    defp eventually(_fun, 0), do: false

    defp eventually(fun, tries) do
      if fun.(), do: true, else: (Process.sleep(10); eventually(fun, tries - 1))
    end
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `mix test test/events_telemetry_test.exs`
Expected: the four new tests FAIL (`subscribe/2` returns `{:error, :not_implemented}`).

- [ ] **Step 3: Implement the GenServer**

In `lib/comn/events/telemetry.ex`, `use GenServer`:

- `start_link(opts)`: `GenServer.start_link(__MODULE__, :ok, name: Keyword.get(opts, :name, __MODULE__))`. State: `%{pid() => reference()}` of monitored subscribers.
- `subscribe(topic, opts)`: `GenServer.call(name, {:subscribe, topic, self()})`.
- `unsubscribe(topic, opts)`: `GenServer.call(name, {:unsubscribe, topic, self()})`.
- Handler id is `{__MODULE__, pid, topic}`. Attach with `:telemetry.attach(id, @event, &__MODULE__.handle_event/4, %{pid: pid, topic: topic})`. Treat `{:error, :already_exists}` as `:ok`. Monitor the pid if not already in state.
- `handle_event(_name, _measurements, %EventStruct{topic: topic} = event, %{pid: pid, topic: topic})`: `send(pid, {:event, topic, event})`, `:ok`. Any other clause: `:ok`.
- On `{:DOWN, _ref, :process, pid, _}`: detach every handler whose id matches `{__MODULE__, ^pid, _}` from `:telemetry.list_handlers(@event)`, drop the pid from state.
- On unsubscribe: `:telemetry.detach(id)` ignoring `{:error, :not_found}`; if no handler for that pid remains, demonitor and drop it.

- [ ] **Step 4: Add to the supervisor**

In `lib/comn/supervisor.ex` children, after the `Comn.Events.Registry` line, add `Comn.Events.Telemetry`. In the moduledoc "Starts:" list add `- `Comn.Events.Telemetry` — `:telemetry` event adapter`.

- [ ] **Step 5: Run to verify pass**

Run: `mix test test/events_telemetry_test.exs test/supervised_event_log_test.exs`
Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add lib/comn/events/telemetry.ex lib/comn/supervisor.ex test/events_telemetry_test.exs
git commit -m "feat(events): Telemetry subscribe/unsubscribe with monitored handlers; supervised"
```

---

### Task 3: Introspection, discovery, docs

**Files:**
- Modify: `lib/comn/events/telemetry.ex` (Comn callbacks)
- Modify: `lib/comn/events.ex:49-59` (`recon/0` adapters, `choices/0`)
- Modify: `lib/comn/discovery.ex:68-71` (module list)
- Modify: `README.md:15,20,50,199,580` and the `lib/` tree listing near line 607
- Modify: `CHANGELOG.md` Unreleased / Added
- Modify: `docs/superpowers/specs/2026-12-17-events-telemetry-design.md` status line
- Test: `test/events_test.exs`, doctests

**Interfaces:**
- Consumes: the module from Tasks 1 and 2.
- Produces: `look/0`, `recon/0`, `choices/0`, `act/1` per `@behaviour Comn`.

- [ ] **Step 1: Write the failing tests**

In `test/events_test.exs`, add:

```elixir
  describe "Comn.Events introspection" do
    test "recon lists the Telemetry adapter" do
      assert Comn.Events.Telemetry in Comn.Events.recon().adapters
      assert "Telemetry" in Comn.Events.choices().adapters
    end
  end
```

In `test/events_telemetry_test.exs` add `doctest Comn.Events.Telemetry` and:

```elixir
  describe "Comn behaviour" do
    test "act/1 broadcasts" do
      attach_raw(self())
      event = EventStruct.new(:test, "telemetry.act.#{System.unique_integer()}", %{})
      assert {:ok, :ok} = Telemetry.act(%{action: :broadcast, event: event})
      assert_receive {:raw, _, _, ^event}
    end

    test "act/1 rejects unknown actions" do
      assert {:error, _} = Telemetry.act(%{action: :nope})
    end
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `mix test test/events_test.exs test/events_telemetry_test.exs`
Expected: new tests FAIL.

- [ ] **Step 3: Implement the Comn callbacks**

In `lib/comn/events/telemetry.ex`:

- `look/0`: `"Events.Telemetry — :telemetry adapter; the EventStruct is the metadata"`. Add as a doctest.
- `recon/0`: `%{backend: :telemetry, event: @event, scope: :local, type: :implementation}`.
- `choices/0`: `%{actions: ["broadcast", "subscribe", "unsubscribe"]}`.
- `act/1`: `%{action: :broadcast, event: e}` to `{:ok, broadcast(e)}`; `%{action: :subscribe, topic: t}` to `{:ok, subscribe(t)}`; `%{action: :unsubscribe, topic: t}` to `{:ok, unsubscribe(t)}`; else `Comn.unknown_action(input)`.

In `lib/comn/events.ex`: add `Comn.Events.Telemetry` to `recon/0` adapters and `"Telemetry"` to `choices/0`. In `lib/comn/discovery.ex` add `Comn.Events.Telemetry` after `Comn.Events.Registry` in the module list.

- [ ] **Step 4: Docs**

- `README.md`: Supervisor row and line 50 and 580 add `Events.Telemetry` to the started list; Events row adds "`:telemetry` adapter"; under the `## Events` section after the NATS example, one sentence and one fence:

```elixir
:telemetry.attach("my-handler", Comn.Events.Telemetry.event_name(), &MyApp.Obs.handle/4, nil)
Comn.Events.Telemetry.broadcast(event)   # metadata is the EventStruct, data untouched
```

- `lib/` tree listing: add `events/telemetry.ex         :telemetry adapter`.
- `CHANGELOG.md` Unreleased / Added: "**`Comn.Events.Telemetry`.** A `Comn.Events` backend that emits each `EventStruct` as the metadata of a `[:comn, :event]` telemetry event. `data` is opaque to the backend. Subscribe by topic; handlers for dead subscribers are detached. `:telemetry` is now an explicit dependency. Started by `Comn.Supervisor`."
- Spec status: `**Status:** Implemented (2026-12-17; plan ...)`.

- [ ] **Step 5: Verify everything**

Run: `mix test && mix credo --strict && mix docs 2>&1 | tail -3`
Expected: all tests pass, credo reports no issues, docs build.

- [ ] **Step 6: Commit**

```bash
git add lib/comn/events/telemetry.ex lib/comn/events.ex lib/comn/discovery.ex README.md CHANGELOG.md docs/superpowers/specs/2026-12-17-events-telemetry-design.md test/events_test.exs test/events_telemetry_test.exs
git commit -m "feat(events): Telemetry adapter introspection, discovery, docs"
```
