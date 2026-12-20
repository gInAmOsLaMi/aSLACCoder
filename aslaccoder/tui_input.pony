use "term"

class TuiInput is ANSINotify
  """
  Decoded-input dispatcher owned by ANSITerm. Forwards terminal events to
  the Tui actor. Assembles multi-byte UTF-8 sequences from the byte-at-a-
  time input stream.
  """
  let _tui: Tui tag
  var _cp: U32 = 0
  var _remaining: USize = 0

  new create(tui: Tui tag) =>
    _tui = tui

  fun ref apply(term: ANSITerm ref, input: U8) =>
    if _remaining > 0 then
      if (input and 0xC0) == 0x80 then
        // Valid continuation byte.
        _cp = (_cp << 6) + (input and 0x3F).u32()
        _remaining = _remaining - 1
        if _remaining == 0 then
          _tui.input_codepoint(_cp)
        end
      else
        // Broken sequence: drop what we have and rehandle this byte.
        _remaining = 0
        _dispatch(input)
      end
      return
    end
    _dispatch(input)

  fun ref _dispatch(input: U8) =>
    if input < 0x80 then
      match input
      | 0x0D => _tui.key_enter() // CR
      | 0x0A => _tui.key_enter() // LF
      | 0x7F => _tui.key_backspace()
      | 0x08 => _tui.key_backspace() // Ctrl+H
      | 0x09 => _tui.key_tab()
      | 0x1B => _tui.key_escape() // lone ESC (ANSITerm flushes it after
        // its escape-sequence timeout)
      else
        if input >= 0x20 then
          _tui.input_codepoint(input.u32())
        end
        // Other control bytes: ignore.
      end
    elseif (input and 0xE0) == 0xC0 then
      _cp = (input and 0x1F).u32()
      _remaining = 1
    elseif (input and 0xF0) == 0xE0 then
      _cp = (input and 0x0F).u32()
      _remaining = 2
    elseif (input and 0xF8) == 0xF0 then
      _cp = (input and 0x07).u32()
      _remaining = 3
    else
      // Invalid lead byte: drop it.
      None
    end

  fun ref up(ctrl: Bool, alt: Bool, shift: Bool) =>
    if ctrl then
      _tui.key_page_up()
    else
      _tui.key_up()
    end

  fun ref down(ctrl: Bool, alt: Bool, shift: Bool) =>
    if ctrl then
      _tui.key_page_down()
    else
      _tui.key_down()
    end

  fun ref left(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_left()

  fun ref right(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_right()

  fun ref delete(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_delete()

  fun ref insert(ctrl: Bool, alt: Bool, shift: Bool) =>
    // Overwrite mode is not supported.
    None

  fun ref home(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_home()

  fun ref end_key(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_end()

  fun ref page_up(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_page_up()

  fun ref page_down(ctrl: Bool, alt: Bool, shift: Bool) =>
    _tui.key_page_down()

  fun ref size(rows: U16, cols: U16) =>
    _tui.resize(rows, cols)

  fun ref closed() =>
    _tui.stdin_closed()

  fun ref prompt(term: ANSITerm ref, value: String) =>
    // Unused: aSLACCoder renders its own input line instead of using
    // Readline, which drives prompts through this callback.
    None
