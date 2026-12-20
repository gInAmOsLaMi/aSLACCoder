use "collections"
use "json"

primitive GhDigest
  """
  Assembles the gh_thread digest from the concatenated curl output.

  The fetch ran three api.github.com URLs in one process with
  --write-out boundaries:

    <issue body>\nCODE=xxx\n@@GHD@@\n<comments body>...\n<reviews body>...

  digest splits, parses each stage, and renders one compact line. The
  reviews stage is 404 for plain issues; that renders as reviews=-
  rather than failing the digest.
  """
  fun digest(raw: String val): String val =>
    let parts = recover trn Array[String val] end
    var rest = raw
    while true do
      try
        let idx = rest.find("\n@@GHD@@\n")?
        parts.push(rest.substring(0, idx))
        rest = rest.substring(idx + 8)
      else
        break
      end
    end
    if rest.size() > 0 then parts.push(rest) end

    if parts.size() < 2 then
      return "GH-DIGEST-ERROR: expected >=2 stages, got " +
        parts.size().string()
    end

    (let issue_v, let _, let have_issue) = _stage(_at(parts, 0))
    let issue = match issue_v
    | let o: JSONObject => o
    else
      return "GH-DIGEST-ERROR: issue stage not an object"
    end
    if not have_issue then
      return "GH-DIGEST-ERROR: issue stage unparseable"
    end

    let state = _field(issue, "state")
    let url = _field(issue, "html_url")
    let comment_n = _field(issue, "comments")
    let is_pr = issue.contains("pull_request")

    let labels: String iso = recover String end
    var first = true
    try
      match issue("labels")?
      | let arr: JSONArray =>
        for v in arr.values() do
          match v
          | let o: JSONObject =>
            if not first then labels.append(",") end
            labels.append(_field(o, "name"))
            first = false
          end
        end
      end
    end

    (let last_author, let last_when) = _last_comment(_at(parts, 1))

    (let rbody, let rcode, let rok) = _stage(_at(parts, 2))
    let review_txt =
      if not rok then
        "-"
      elseif rcode != "200" then
        "-"
      else
        var count: I64 = 0
        var latest = "-"
        match rbody
        | let arr: JSONArray =>
          for v in arr.values() do
            count = count + 1
            match v
            | let o: JSONObject =>
              let who = _sub_field(o, "user", "login")
              latest = _field(o, "state") + "(" + who + ")"
            end
          end
        end
        count.string() + ":" + latest
      end

    "STATE=" + state +
      " | LABELS=" + (recover val consume labels end) +
      " | COMMENTS=" + comment_n +
      " | LAST=" + last_author + "@" + last_when +
      " | PR=" + (if is_pr then "yes" else "no" end) +
      " | REVIEWS=" + review_txt +
      " | URL=" + url

  fun tag _at(parts: Array[String val] box, i: USize): String val =>
    try parts(i)? else "" end

  fun tag _stage(chunk: String val): (JSONObject | JSONArray | None,
    String val, Bool)
  =>
    """
    Split "<body>\nCODE=xxx"; parse the body JSON. Returns (value, code,
    ok) where ok means both the CODE marker and a JSON object/array
    parsed.
    """
    try
      let cut = chunk.rfind("\nCODE=")?
      let body: String val = chunk.substring(0, cut)
      let code = chunk.substring(cut + 6).trim()
      match JSONParser.parse(body)
      | let o: JSONObject => (o, code, true)
      | let a: JSONArray => (a, code, true)
      else
        (None, code, false)
      end
    else
      (None, "", false)
    end

  fun tag _field(o: JSONObject, key: String): String val =>
    try
      match o(key)?
      | let s: String => s
      | let i: I64 => i.string()
      else ""
      end
    else "" end

  fun tag _sub_field(o: JSONObject, outer: String, inner: String):
    String val
  =>
    try
      match o(outer)?
      | let n: JSONObject => _field(n, inner)
      else ""
      end
    else "" end

  fun tag _last_comment(body: String val): (String val, String val) =>
    """
    Author and timestamp of the newest comment; "-"/"-" when the stage
    is missing, unparsable, or empty.
    """
    (let v, let _, let ok) = _stage(body)
    if not ok then return ("-", "-") end
    match v
    | let arr: JSONArray =>
      var author = "-"
      var when = "-"
      for c in arr.values() do
        match c
        | let o: JSONObject =>
          author = _sub_field(o, "user", "login")
          when = _field(o, "created_at")
        end
      end
      (author, when)
    else
      ("-", "-")
    end
