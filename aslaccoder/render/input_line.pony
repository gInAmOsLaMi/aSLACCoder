class InputLine
  """
  Editable single-line input buffer with command history.

  The buffer stores codepoints, so multi-byte characters insert and delete
  as single units. Owned by a single actor; not sendable.
  """

  embed _chars: Array[U32] = Array[U32]
  var _cursor: USize = 0
  embed _history: Array[Array[U32]] = Array[Array[U32]]
  var _browsing: (USize | None) = None
  embed _draft: Array[U32] = Array[U32]

  fun text(): String iso^ =>
    """
    The current line content.
    """
    var s = recover String end
    for cp in _chars.values() do
      s.push_utf32(cp)
    end
    s

  fun cursor(): USize =>
    """
    The cursor position as a codepoint index.
    """
    _cursor

  fun size(): USize =>
    """
    The number of codepoints in the buffer.
    """
    _chars.size()

  fun ref insert(cp: U32) =>
    """
    Insert a codepoint at the cursor.
    """
    _leave_browsing()
    try
      _chars.insert(_cursor, cp)?
    else
      _Unreachable()
    end
    _cursor = _cursor + 1

  fun ref backspace() =>
    """
    Delete the codepoint before the cursor, if any.
    """
    _leave_browsing()
    if _cursor > 0 then
      _cursor = _cursor - 1
      try
        _chars.delete(_cursor)?
      else
        _Unreachable()
      end
    end

  fun ref delete_forward() =>
    """
    Delete the codepoint at the cursor, if any.
    """
    _leave_browsing()
    if _cursor < _chars.size() then
      try
        _chars.delete(_cursor)?
      else
        _Unreachable()
      end
    end

  fun ref move_left() =>
    if _cursor > 0 then
      _cursor = _cursor - 1
    end

  fun ref move_right() =>
    if _cursor < _chars.size() then
      _cursor = _cursor + 1
    end

  fun ref move_home() =>
    _cursor = 0

  fun ref move_end() =>
    _cursor = _chars.size()

  fun ref submit(): String =>
    """
    Take the line: clear the buffer, record it in history, and return it.
    """
    let line: String = text()
    let entry = Array[U32](_chars.size())
    for cp in _chars.values() do
      entry.push(cp)
    end
    _chars.truncate(0)
    _cursor = 0
    _browsing = None
    _draft.truncate(0)
    if entry.size() > 0 then
      _history.push(entry)
    end
    line

  fun ref clear() =>
    """
    Discard the buffer without recording it in history.
    """
    _chars.truncate(0)
    _cursor = 0
    _browsing = None
    _draft.truncate(0)

  fun ref history_prev(): Bool =>
    """
    Move to an older history line. False when there is no older line.
    """
    if _history.size() == 0 then
      return false
    end
    match _browsing
    | None =>
      // Save what is being edited and start from the newest entry.
      _draft.truncate(0)
      for cp in _chars.values() do
        _draft.push(cp)
      end
      _browsing = _history.size() - 1
    | let idx: USize =>
      if idx == 0 then
        return false
      end
      _browsing = idx - 1
    end
    _load_browsed()
    true

  fun ref history_next(): Bool =>
    """
    Move to a newer history line. False when not browsing. Past the newest
    entry, the saved draft is restored.
    """
    match _browsing
    | None =>
      false
    | let idx: USize =>
      if idx < (_history.size() - 1) then
        _browsing = idx + 1
        _load_browsed()
        true
      else
        _browsing = None
        _chars.truncate(0)
        for cp in _draft.values() do
          _chars.push(cp)
        end
        _cursor = _chars.size()
        _draft.truncate(0)
        true
      end
    end

  fun ref _load_browsed() =>
    match _browsing
    | let idx: USize =>
      try
        let entry = _history(idx)?
        _chars.truncate(0)
        for cp in entry.values() do
          _chars.push(cp)
        end
        _cursor = _chars.size()
      else
        _Unreachable()
      end
    end

  fun ref _leave_browsing() =>
    """
    Editing while browsing history adopts the browsed line for editing and
    drops the saved draft.
    """
    match _browsing
    | let _: USize =>
      _browsing = None
      _draft.truncate(0)
    end
