require "json"
require "socket"

module Gum::TUI
  # The messages a session server and its clients exchange, one JSON object per line.
  #
  # A client sends `hello` (`pane`, `mouse`, `input`), then `frame` (`view`) for each frame and `bye` at the end; the
  # server answers with `size` once the pane is the client's, then `key`, `paste`, `mouse` and `size` events.
  # `info` asks for `log`, the session's log terminal, and `stop` ends the session.
  module Wire
    # Returns *msg* as a line, or nil for a message no client gets.
    def self.encode(msg : Msg) : String?
      case msg
      when KeyMsg
        k = msg.key
        {t: "key", code: k.code, text: k.text, ctrl: k.ctrl?, alt: k.alt?, shift: k.shift?}.to_json
      when PasteMsg
        {t: "paste", text: msg.text}.to_json
      when MouseMsg
        {t: "mouse", button: msg.button.to_s, x: msg.x, y: msg.y, release: msg.release?, shift: msg.shift?,
         alt: msg.alt?, ctrl: msg.ctrl?, motion: msg.motion?}.to_json
      when ResizeMsg
        {t: "size", width: msg.width, height: msg.height}.to_json
      end
    end

    # Returns the event *line* holds, or nil when it holds none.
    def self.decode(line : String) : Msg?
      any = JSON.parse(line)
      case any["t"]?.try(&.as_s?)
      when "key"
        KeyMsg.new(Key.new(any["code"].as_s, any["text"].as_s, ctrl: flag(any, "ctrl"), alt: flag(any, "alt"),
          shift: flag(any, "shift")))
      when "paste"
        PasteMsg.new(any["text"].as_s)
      when "mouse"
        button = MouseMsg::Button.parse?(any["button"].as_s) || return nil
        MouseMsg.new(button, any["x"].as_i, any["y"].as_i, release: flag(any, "release"), shift: flag(any, "shift"),
          alt: flag(any, "alt"), ctrl: flag(any, "ctrl"), motion: flag(any, "motion"))
      when "size"
        ResizeMsg.new(any["width"].as_i, any["height"].as_i)
      end
    rescue JSON::ParseException | KeyError | TypeCastError
      nil
    end

    private def self.flag(any : JSON::Any, key : String) : Bool
      any[key]?.try(&.as_bool?) || false
    end
  end

  # A program's link to a pane of a session server.
  class Remote
    getter size : ResizeMsg
    @last : String? = nil

    def initialize(@socket : UNIXSocket, @size : ResizeMsg)
    end

    # Connects to the session server at *path* for the pane *pane* (nil for the focused one) and waits for the
    # pane; returns nil when no server answers. A client without *input* leaves the focus where it is.
    def self.connect(path : String, pane : String?, mouse : Bool, input : Bool = true) : Remote?
      socket = UNIXSocket.new(path)
      socket.sync = true
      socket.puts({t: "hello", pane: pane, mouse: mouse, input: input}.to_json)
      while line = socket.gets
        if (msg = Wire.decode(line)).is_a?(ResizeMsg)
          return new(socket, msg)
        end
      end
      socket.close
      nil
    rescue Socket::Error | IO::Error
      nil
    end

    # Returns the next event from the server, or nil once it is gone.
    def receive : Msg?
      while line = @socket.gets
        msg = Wire.decode(line)
        return msg if msg
      end
      nil
    rescue IO::Error
      nil
    end

    # Shows *view* in the pane.
    def render(view : String) : Nil
      return if view == @last
      @last = view
      @socket.puts({t: "frame", view: view}.to_json)
    rescue IO::Error
    end

    # Gives the pane back.
    def close : Nil
      @socket.puts({t: "bye"}.to_json)
      @socket.close
    rescue IO::Error
    end
  end
end
