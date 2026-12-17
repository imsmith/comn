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
