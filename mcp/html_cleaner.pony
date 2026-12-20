use "collections"
use "json"
use "uri"

primitive HTMLCleaner
  """
  Utilities for cleaning and extracting content from HTML.
  """

  fun extract_title(html: String): String =>
    let lower = html.lower()
    try
      let start_tag = lower.find("<title")?
      let gt = lower.find(">", start_tag)? + 1
      let end_tag = lower.find("</title>", gt)?
      let raw = html.substring(gt, end_tag)
      raw.strip()
      _decode_entities(consume raw)
    else
      ""
    end

  fun strip_html(html: String, max_len: USize = 0): String =>
    let limit = if max_len == 0 then html.size() + 1 else max_len end
    (let chunk, _, _) = strip_html_chunk(html, 0, limit)
    chunk

  fun strip_html_chunk(
    html: String,
    offset: USize = 0,
    limit: USize = 15_000)
    : (String, USize, Bool)
  =>
  """
  Strips HTML tags from a chunk of text starting at offset with limit.
  Returns (cleaned_text, total_chars, has_more).
  """
    let no_scripts = _remove_block(html, "<script", "</script>")
    let no_styles = _remove_block(no_scripts, "<style", "</style>")
    let out = recover iso String(no_styles.size()) end
    var in_tag = false
    var last_space = true

    for b in no_styles.values() do
      if b == '<' then
        in_tag = true
      elseif b == '>' then
        in_tag = false
        if not last_space then
          out.push(' ')
          last_space = true
        end
      elseif not in_tag then
        if (b == ' ') or (b == '\n') or (b == '\r') or (b == '\t') then
          if not last_space then
            out.push(' ')
            last_space = true
          end
        else
          out.push(b)
          last_space = false
        end
      end
    end
    out.strip()
    let decoded = _decode_entities(consume out)
    let total = decoded.size()

    if offset >= total then
      ("", total, false)
    else
      let end_pos = (offset + limit).min(total)
      let has_more = end_pos < total
      let slice: String val = decoded.substring(offset.isize(), end_pos.isize())
      let text: String val = if has_more then slice + "..." else slice end
      (text, total, has_more)
    end

  fun extract_links(
    html: String,
    base_url: String = ""): JSONArray =>
  """
  Extracts unique links from HTML, optionally resolving relative to base_url.
  """
    var arr = JSONArray
    let seen = Set[String]
    let lower = html.lower()
    var pos: ISize = 0
    let base_uri: (URI val | None) =
      if base_url.size() > 0 then
        match ParseURI(base_url)
        | let u: URI val => u
        else None
        end
      else None
      end

    while true do
      try
        let a_start = lower.find("<a", pos)?
        let tag_end = lower.find(">", a_start)?
        let href_idx = lower.find("href=", a_start)?
        if href_idx < tag_end then
          let q_pos = href_idx + 5
          let quote = html(q_pos.usize())?
          if (quote == '"') or (quote == '\'') then
            let val_start = q_pos + 1
            let q_str = String.from_array([quote])
            let val_end = html.find(q_str, val_start)?
            let raw_link = html.substring(val_start, val_end)
            raw_link.replace("\\", "/")
            raw_link.strip()
            let clean_link: String val = consume raw_link
            let link_lower = clean_link.lower()

            if (clean_link.size() > 0) and
              (not clean_link.at("#", 0)) and
              (not link_lower.at("javascript:", 0))
            then
              let resolved = _resolve_link(clean_link, base_uri)
              if not seen.contains(resolved) then
                seen.set(resolved)
                arr = arr.push(resolved)
              end
            end
          end
        end
        pos = tag_end + 1
      else
        break
      end
    end
    arr

  fun _resolve_link(link: String, base_uri: (URI val | None)): String =>
    match base_uri
    | let b: URI val =>
      match ParseURI(link)
      | let rel: URI val =>
        match ResolveURI(b, rel)
        | let full: URI val => full.string()
        else link
        end
      else link
      end
    else link
    end

  fun _decode_entities(text: String): String =>
    let s = text.clone()
    s.replace("&nbsp;", " ")
    s.replace("&amp;", "&")
    s.replace("&lt;", "<")
    s.replace("&gt;", ">")
    s.replace("&quot;", "\"")
    s.replace("&#39;", "'")
    s.replace("&apos;", "'")
    s.replace("&rsquo;", "'")
    s.replace("&lsquo;", "'")
    s.replace("&rdquo;", "\"")
    s.replace("&ldquo;", "\"")
    s.replace("&mdash;", "—")
    s.replace("&ndash;", "–")
    s.replace("&para;", "")
    s.strip()
    consume s

  fun _remove_block(src: String, open_tag: String, close_tag: String): String =>
    var cur = src
    while true do
      let lower = cur.lower()
      try
        let s = lower.find(open_tag)?
        let e = lower.find(close_tag, s)? + close_tag.size().isize()
        let next = recover iso String(cur.size()) end
        next.append(cur.substring(0, s))
        next.push(' ')
        next.append(cur.substring(e))
        cur = consume next
      else
        break
      end
    end
    cur

