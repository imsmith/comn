defmodule Comn.Events.Telemetry do
  @moduledoc """
  `:telemetry` adapter for the `Comn.Events` system.

  `broadcast/1` executes the `[:comn, :event]` telemetry event with the
  `Comn.Events.EventStruct` itself as the metadata, whole and untouched.
  `data` is opaque to this adapter: no field of it is read, nothing is
  unwrapped, no payload type is treated specially, and no ids are made.
  Measurements are `%{system_time: System.system_time()}`.

  `subscribe/2` attaches a telemetry handler that forwards events whose
  `topic` matches to the calling process as `{:event, topic, event}`, the
  same shape `Comn.Events.Registry` delivers. A small named GenServer,
  started by `Comn.Supervisor`, monitors subscribers and detaches their
  handlers when they exit. `broadcast/1` never touches that process.

  Also implements `@behaviour Comn` for uniform introspection.

  ## Examples

      iex> Comn.Events.Telemetry.event_name()
      [:comn, :event]

      iex> Comn.Events.Telemetry.look()
      "Events.Telemetry — :telemetry adapter; the EventStruct is the metadata"
  """

  @behaviour Comn.Events
  @behaviour Comn

  use GenServer

  alias Comn.Events.EventStruct

  @event [:comn, :event]

  @doc "The telemetry event name every broadcast executes."
  @spec event_name() :: [atom()]
  def event_name, do: @event

  @impl Comn.Events
  def broadcast(%EventStruct{} = event) do
    :telemetry.execute(@event, %{system_time: System.system_time()}, event)
  end

  @doc "Starts the subscriber-monitor process. Accepts `:name` (default `#{inspect(__MODULE__)}`)."
  @impl Comn.Events
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Subscribes the calling process to `topic`. Events arrive as `{:event, topic, event}`."
  @impl Comn.Events
  def subscribe(topic, opts \\ []) do
    GenServer.call(Keyword.get(opts, :name, __MODULE__), {:subscribe, topic, self()})
  end

  @doc "Removes the calling process's subscription to `topic`."
  @impl Comn.Events
  def unsubscribe(topic, opts \\ []) do
    GenServer.call(Keyword.get(opts, :name, __MODULE__), {:unsubscribe, topic, self()})
  end

  @doc false
  def handle_event(_name, _measurements, %EventStruct{topic: topic} = event, %{
        pid: pid,
        topic: topic
      }) do
    send(pid, {:event, topic, event})
    :ok
  end

  def handle_event(_name, _measurements, _metadata, _config), do: :ok

  # Server callbacks — state is %{pid => monitor_ref}

  @impl GenServer
  def init(:ok), do: {:ok, %{}}

  @impl GenServer
  def handle_call({:subscribe, topic, pid}, _from, monitors) do
    case :telemetry.attach(handler_id(pid, topic), @event, &__MODULE__.handle_event/4, %{
           pid: pid,
           topic: topic
         }) do
      :ok -> :ok
      {:error, :already_exists} -> :ok
    end

    {:reply, :ok, Map.put_new_lazy(monitors, pid, fn -> Process.monitor(pid) end)}
  end

  def handle_call({:unsubscribe, topic, pid}, _from, monitors) do
    :telemetry.detach(handler_id(pid, topic))

    if handlers_for(pid) == [] do
      {ref, monitors} = Map.pop(monitors, pid)
      if ref, do: Process.demonitor(ref, [:flush])
      {:reply, :ok, monitors}
    else
      {:reply, :ok, monitors}
    end
  end

  @impl GenServer
  def handle_info({:DOWN, _ref, :process, pid, _reason}, monitors) do
    for id <- handlers_for(pid), do: :telemetry.detach(id)
    {:noreply, Map.delete(monitors, pid)}
  end

  defp handler_id(pid, topic), do: {__MODULE__, pid, topic}

  defp handlers_for(pid) do
    for %{id: {__MODULE__, ^pid, _} = id} <- :telemetry.list_handlers(@event), do: id
  end

  # Comn callbacks

  @impl Comn
  def look, do: "Events.Telemetry — :telemetry adapter; the EventStruct is the metadata"

  @impl Comn
  def recon, do: %{backend: :telemetry, event: @event, scope: :local, type: :implementation}

  @impl Comn
  def choices, do: %{actions: ["broadcast", "subscribe", "unsubscribe"]}

  @impl Comn
  def act(%{action: :broadcast, event: event}), do: {:ok, broadcast(event)}
  def act(%{action: :subscribe, topic: topic}), do: {:ok, subscribe(topic)}
  def act(%{action: :unsubscribe, topic: topic}), do: {:ok, unsubscribe(topic)}
  def act(input), do: Comn.unknown_action(input)
end
