defmodule Comn.Events.TelemetryTest do
  use ExUnit.Case, async: true

  alias Comn.Errors.ErrorStruct
  alias Comn.Events.EventStruct
  alias Comn.Events.Telemetry

  doctest Comn.Events.Telemetry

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
      not_an_event = Enum.into([topic: "x"], %{})
      assert_raise FunctionClauseError, fn -> Telemetry.broadcast(not_an_event) end
    end
  end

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
      if fun.() do
        true
      else
        Process.sleep(10)
        eventually(fun, tries - 1)
      end
    end
  end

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
end
