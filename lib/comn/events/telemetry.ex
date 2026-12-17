defmodule Comn.Events.Telemetry do
  @moduledoc """
  `:telemetry` adapter for the `Comn.Events` system.

  `broadcast/1` executes the `[:comn, :event]` telemetry event with the
  `Comn.Events.EventStruct` itself as the metadata, whole and untouched.
  `data` is opaque to this adapter: no field of it is read, nothing is
  unwrapped, no payload type is treated specially, and no ids are made.
  Measurements are `%{system_time: System.system_time()}`.

  Also implements `@behaviour Comn` for uniform introspection.

  ## Examples

      iex> Comn.Events.Telemetry.event_name()
      [:comn, :event]
  """

  @behaviour Comn.Events
  @behaviour Comn

  alias Comn.Events.EventStruct

  @event [:comn, :event]

  @doc "The telemetry event name every broadcast executes."
  @spec event_name() :: [atom()]
  def event_name, do: @event

  @impl Comn.Events
  def broadcast(%EventStruct{} = event) do
    :telemetry.execute(@event, %{system_time: System.system_time()}, event)
  end

  @impl Comn.Events
  def start_link(_opts), do: {:error, :not_implemented}

  @impl Comn.Events
  def subscribe(_topic, _opts \\ []), do: {:error, :not_implemented}

  @impl Comn.Events
  def unsubscribe(_topic, _opts \\ []), do: {:error, :not_implemented}

  # Comn callbacks

  @impl Comn
  def look, do: "Events.Telemetry — :telemetry adapter; the EventStruct is the metadata"

  @impl Comn
  def recon, do: %{backend: :telemetry, event: @event, scope: :local, type: :implementation}

  @impl Comn
  def choices, do: %{actions: ["broadcast"]}

  @impl Comn
  def act(input), do: Comn.unknown_action(input)
end
