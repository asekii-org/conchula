module Conchula::Commands::Session
  # :nodoc:
  #
  # Hands the events that commands emit to the commands listening for them. An event nobody listens for is held for the
  # first listener that asks for it, so a listener may start late or return between two events.
  class Events
    # Events held while nobody listens for them; the oldest go first.
    HELD = 256
    # Events waiting for one listener to read them. A listener that falls further behind is cut off.
    QUEUED = 1024

    # :nodoc:
    class Event
      getter id : Int64
      getter name : String
      getter data : String
      # Listeners that got the event or are about to.
      property holders = 0

      def initialize(@id : Int64, @name : String, @data : String)
      end
    end

    # :nodoc:
    class Listener
      getter socket : UNIXSocket
      getter queue = Channel(Event).new(QUEUED)

      # Takes events named in *names*, or all when empty, and *count* of them, or any number when 0.
      def initialize(@socket : UNIXSocket, @names : Array(String), @count : Int32)
        @queued = 0
      end

      def wants?(event : Event) : Bool
        !done? && (@names.empty? || @names.includes?(event.name))
      end

      def done? : Bool
        @count > 0 && @queued >= @count
      end

      # Queues *event* without waiting, and returns whether there was room.
      def offer(event : Event) : Bool
        select
        when @queue.send(event)
          @queued += 1
          event.holders += 1
          true
        else
          false
        end
      end
    end

    @last_id = 0_i64
    @held = [] of Event
    @listeners = [] of Listener

    def emit(name : String, data : String) : Nil
      deliver(Event.new(@last_id += 1, name, data))
    end

    # Sends events to *socket*, one JSON line each, and closes it after *count* of them.
    def listen(socket : UNIXSocket, names : Array(String), count : Int32) : Nil
      listener = Listener.new(socket, names, count)
      @listeners << listener
      spawn { write(listener) }
      spawn do
        socket.read_byte rescue nil
        drop(listener)
      end
      @held.reject! { |event| listener.wants?(event) && listener.offer(event) }
      drop(listener) if listener.done?
    end

    # Cuts off every listener.
    def close : Nil
      @listeners.dup.each do |listener|
        drop(listener)
        listener.socket.close rescue nil
      end
    end

    private def deliver(event : Event) : Nil
      @listeners.dup.each do |listener|
        next unless listener.wants?(event)
        drop(listener) if !listener.offer(event) || listener.done?
      end
      hold(event) if event.holders == 0
    end

    private def hold(event : Event) : Nil
      @held.insert(@held.index { |other| other.id > event.id } || @held.size, event)
      @held.shift if @held.size > HELD
    end

    # Ends the queue of *listener*; what is in it is still written.
    private def drop(listener : Listener) : Nil
      listener.queue.close if @listeners.delete(listener)
    end

    # Runs in a fiber of its own, so that a listener that does not read holds up nobody else.
    private def write(listener : Listener) : Nil
      while event = listener.queue.receive?
        begin
          listener.socket.puts({name: event.name, data: event.data}.to_json)
          listener.socket.flush
        rescue IO::Error
          drop(listener)
          event.holders -= 1
          deliver(event) if event.holders == 0
        end
      end
      listener.socket.close rescue nil
    end
  end
end
