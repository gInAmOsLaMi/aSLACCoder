primitive MDRenderer
  """
  HTML -> Markdown for fetch results. Thin entry over MDJob.
  """
  fun render(html: String val): String val =>
    let no_script =
      HTMLCleaner._remove_block(html, "<script", "</script>")
    let src = HTMLCleaner._remove_block(no_script, "<style", "</style>")
    MDJob(consume src).run()

class \nodoc\ MDJob
  """
  One-pass markdown render of HTML text.

  Text bytes stream into _out with whitespace collapsed (verbatim
  inside <pre>); known tags emit markdown markers at their position.
  Unknown tags are consumed silently; a stray '<' stays as text.
  Headings, links, emphasis, code, lists, quotes, and rules render as
  markdown; entities decode at the end.
  """
  let _src: String val
  var _out: String trn = String
  var _list: Array[USize] trn = Array[USize]
  var _quote: USize = 0
  var _pre: Bool = false
  var _link: (String val | None) = None
  var _open_mark: Bool = false
  var _i: ISize = 0

  new create(src: String val) =>
    _src = src

  fun ref run(): String val =>
    let n = _src.size().isize()
    while _i < n do
      let ch = try _src(_i.usize())? else break end
      if ch == '<' then
        try
          (let tg, let next) = _read_tag(_src, _i)?
          _i = next
          try _tag(tg)? end
          continue
        end
      end
      if _pre then
        _out.push(ch)
      elseif (ch == ' ') or (ch == '\n') or (ch == '\t') or (ch == '\r')
      then
        _space()
      else
        _out.push(ch)
        _open_mark = false
      end
      _i = _i + 1
    end
    let done: String val = HTMLCleaner._decode_entities(_out.clone())
    done.trim()

  fun ref _tag(tg: Tag val) ? =>
    let nm = tg.name
    if not tg.closing then
      if (nm == "h1") or (nm == "h2") or (nm == "h3") or
        (nm == "h4") or (nm == "h5") or (nm == "h6")
      then
        _nl()
        let level = (try nm(1)? else '1' end) - '0'
        var h: USize = 0
        while h < level.usize() do _out.push('#'); h = h + 1 end
        _out.push(' ')
      elseif nm == "p" then
        _nl()
        _nl()
      elseif nm == "br" then
        _out.push('\n')
      elseif nm == "a" then
        _out.push('[')
        _open_mark = true
        match tg.href
        | let hv: String val => _link = hv
        | None => None
        end
      elseif nm == "ul" then
        _list.push(0)
      elseif nm == "ol" then
        _list.push(1)
      elseif nm == "li" then
        _nl()
        let depth = _list.size()
        if depth == 0 then
          _out.append("- ")
        else
          match _list(depth - 1)?
          | 0 => _out.append("- ")
          | let num: USize =>
            _out.append(num.string() + ". ")
            try _list.update(depth - 1, num + 1)? end
          end
        end
      elseif nm == "blockquote" then
        _quote = _quote + 1
        _nl()
        var k: USize = 0
        while k < _quote do _out.push('>'); k = k + 1 end
        _out.push(' ')
      elseif nm == "pre" then
        _pre = true
        _nl()
        _out.append("```\n")
      elseif nm == "code" then
        _out.push('`')
        _open_mark = true
      elseif (nm == "strong") or (nm == "b") then
        _out.append("**")
        _open_mark = true
      elseif (nm == "em") or (nm == "i") then
        _out.push('*')
        _open_mark = true
      elseif nm == "hr" then
        _nl()
        _out.append("---")
        _nl()
      end
    else
      if nm == "a" then
        _out.append("](")
        match _link
        | let hv: String val => _out.append(hv)
        | None => None
        end
        _out.push(')')
        _link = None
        _open_mark = false
      elseif (nm == "pre") and _pre then
        _pre = false
        _out.append("\n```")
        _nl()
      elseif nm == "code" then
        _out.push('`')
        _open_mark = false
      elseif (nm == "strong") or (nm == "b") then
        _out.append("**")
        _open_mark = false
      elseif (nm == "em") or (nm == "i") then
        _out.push('*')
        _open_mark = false
      elseif (nm == "ul") or (nm == "ol") then
        try _list.pop()? end
      elseif (nm == "h1") or (nm == "h2") or (nm == "h3") or
        (nm == "h4") or (nm == "h5") or (nm == "h6") or (nm == "p")
      then
        _nl()
      end
    end

  fun ref _space() =>
    """
    Emit at most one space between words; never leading, never right
    after a block marker or newline.
    """
    if _out.size() == 0 then return end
    let last = try _out.at_offset(-1)? else return end
    if (last == ' ') or (last == '\n') then return end
    if _open_mark then
      match last
      | '*' | '`' | '[' => return
      end
    end
    _out.push(' ')

  fun ref _nl() =>
    if _out.size() == 0 then return end
    let lastc = try _out.at_offset(-1)? else return end
    if lastc != '\n' then
      _out.push('\n')
    end

  fun tag _read_tag(s: String val, pos: ISize): (Tag, ISize) ? =>
    """
    Parse the tag starting at '<'; return it and the index after '>'.
    Raises when the '<' does not begin a tag name (stray '<').
    """
    var i = pos + 1
    var closing = false
    if (i < s.size().isize()) and (s(i.usize())? == '/') then
      closing = true
      i = i + 1
    end
    let name_start = i
    while (i < s.size().isize()) and _name_char(s(i.usize())?) do
      i = i + 1
    end
    if i == name_start then error end
    let raw = s.substring(name_start, i)
    let nm: String val = recover val raw.lower() end

    var href: (String val | None) = None
    let gt = try s.find(">", i)? else s.size().isize() end
    if nm == "a" then
      href = _attr_value(s.substring(i, gt), "href")
    end
    (Tag(nm, closing, href), gt + 1)

  fun tag _name_char(c: U8): Bool =>
    ((c >= 'a') and (c <= 'z')) or ((c >= 'A') and (c <= 'Z')) or
      ((c >= '0') and (c <= '9'))

  fun tag _attr_value(
    attrs: String val,
    key: String val): (String val | None)
  =>
    try
      let ati = attrs.find(key)?
      let eqi = attrs.find("=", ati + key.size().isize())?
      var q = eqi + 1
      let quote = attrs(q.usize())?
      let quoted = (quote == '"') or (quote == '\'')
      if quoted then q = q + 1 end
      if quoted then
        let qs: String val = recover val String.from_array([quote]) end
        let end_q = try attrs.find(qs, q)? else attrs.size().isize() end
        attrs.substring(q, end_q)
      else
        var e = q
        while (e < attrs.size().isize()) and (attrs(e.usize())? != ' ') do
          e = e + 1
        end
        attrs.substring(q, e)
      end
    else
      None
    end

class \nodoc\ val Tag
  """
  One parsed tag: lowercase name, closing flag, href for anchors.
  """
  let name: String val
  let closing: Bool
  let href: (String val | None)

  new val create(
    name': String val,
    closing': Bool,
    href': (String val | None))
  =>
    name = name'
    closing = closing'
    href = href'
