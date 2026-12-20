use "files"
use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestResolve)
    test(_TestReadFile)
    test(_TestWriteFile)
    test(_TestEditFile)
    test(_TestListDir)
    test(_TestSearch)


primitive \nodoc\ _Tmp
  """
  Workspace helpers for the tool tests.
  """
  fun make(name: String val, auth: AmbientAuth): String val =>
    """
    A fresh empty workspace directory; removes any previous run's copy.
    """
    let path: String val = "/tmp/aslaccoder-tools-test-".add(name)
    let fp = FilePath(FileAuth(auth), path)
    if fp.exists() then
      fp.remove()
    end
    fp.mkdir()
    path

  fun write(
    auth: AmbientAuth,
    workspace: String val,
    rel: String val,
    content: String val)
    =>
    """
    Create a file in the workspace (test fixture).
    """
    let path: String val = workspace.add("/").add(rel)
    let fp = FilePath(FileAuth(auth), path)
    match CreateFile(fp)
    | let f: File =>
      f.write(content)
      f.flush()
    | let _: FileErrNo =>
      None
    end

  fun count_lines(s: String val): USize =>
    """
    The number of lines in s (a string with no newline counts as one).
    """
    var n: USize = 1
    var pos: USize = 0
    var done = false
    while not done do
      try
        let nl = s.find("\n", pos.isize())?
        pos = (nl + 1).usize()
        n = n + 1
      else
        done = true
      end
    end
    n


class \nodoc\ iso _TestResolve is UnitTest
  fun name(): String => "tools/resolve"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("resolve", auth)
    let ops = WorkspaceOps(auth, ws)

    match ops.resolve("hello.txt")
    | let p: String val =>
      h.assert_eq[String](ws.add("/").add("hello.txt"), p)
    | PathRejected =>
      h.fail("relative path inside the workspace should resolve")
    end

    match ops.resolve(".")
    | let p: String val =>
      h.assert_eq[String](ws, p)
    | PathRejected =>
      h.fail(". should resolve to the workspace")
    end

    // Lexical .. that stays inside resolves normally.
    match ops.resolve("sub/../inside.txt")
    | let p: String val =>
      h.assert_eq[String](ws.add("/").add("inside.txt"), p)
    | PathRejected =>
      h.fail("sub/../inside.txt should stay inside the workspace")
    end

    // Escapes are rejected.
    let bad = [".."; "../escape"; "/etc/passwd"; "sub/../../outside"; ""]
    for b in bad.values() do
      match ops.resolve(b)
      | let _: String val =>
        h.fail(("escape accepted: ").add(b))
      | PathRejected =>
        None
      end
    end


class \nodoc\ iso _TestReadFile is UnitTest
  fun name(): String => "tools/read-file"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("read", auth)
    let ops = WorkspaceOps(auth, ws)
    _Tmp.write(auth, ws, "hello.txt", "hello world\n")

    let content: String val = ops.read_file("hello.txt")
    h.assert_eq[String]("hello world\n", content)

    let missing: String val = ops.read_file("nope.txt")
    h.assert_true(missing.contains("file not found"))

    let escaped: String val = ops.read_file("/etc/passwd")
    h.assert_true(escaped.contains("outside the workspace"))


class \nodoc\ iso _TestWriteFile is UnitTest
  fun name(): String => "tools/write-file"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("write", auth)
    let ops = WorkspaceOps(auth, ws)

    // Create.
    let r1: String val = ops.write_file("new.txt", "first content")
    h.assert_true(r1.contains("wrote"))
    let c1: String val = ops.read_file("new.txt")
    h.assert_eq[String]("first content", c1)

    // Overwrite replaces the whole file; no old tail may survive.
    let r2: String val = ops.write_file("new.txt", "second")
    h.assert_true(r2.contains("wrote"))
    let c2: String val = ops.read_file("new.txt")
    h.assert_eq[String]("second", c2)

    // Outside the workspace is refused.
    let escaped: String val = ops.write_file("/tmp/pwned.txt", "x")
    h.assert_true(escaped.contains("outside the workspace"))

    // Nested paths create their folder chain.
    let r3: String val = ops.write_file("deep/nested/dir/file.txt", "n")
    h.assert_true(r3.contains("wrote"))
    let c3: String val = ops.read_file("deep/nested/dir/file.txt")
    h.assert_eq[String]("n", c3)


class \nodoc\ iso _TestEditFile is UnitTest
  fun name(): String => "tools/edit-file"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("edit", auth)
    let ops = WorkspaceOps(auth, ws)
    _Tmp.write(auth, ws, "edit.txt", "alpha\nbeta\ngamma\n")

    let r: String val = ops.edit_file("edit.txt", "beta", "BETA")
    h.assert_true(r.contains("edited"))
    let content: String val = ops.read_file("edit.txt")
    h.assert_eq[String]("alpha\nBETA\ngamma\n", content)

    let nf: String val = ops.edit_file("edit.txt", "zeta", "x")
    h.assert_true(nf.contains("not found"))

    _Tmp.write(auth, ws, "amb.txt", "x\nx\n")
    let amb: String val = ops.edit_file("amb.txt", "x", "y")
    h.assert_true(amb.contains("more than once"))


class \nodoc\ iso _TestListDir is UnitTest
  fun name(): String => "tools/list-dir"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("list", auth)
    let ops = WorkspaceOps(auth, ws)
    _Tmp.write(auth, ws, "a.txt", "a")
    _Tmp.write(auth, ws, "b.txt", "b")

    let listing: String val = ops.list_dir(".")
    h.assert_true(listing.contains("a.txt"))
    h.assert_true(listing.contains("b.txt"))
    // Exactly the two files: no "." or ".." entries leak in.
    h.assert_eq[USize](2, _Tmp.count_lines(listing))

    let missing: String val = ops.list_dir("nope")
    h.assert_true(missing.contains("directory not found"))


class \nodoc\ iso _TestSearch is UnitTest
  fun name(): String => "tools/search"

  fun ref apply(h: TestHelper) =>
    let auth = h.env.root
    let ws = _Tmp.make("search", auth)
    let ops = WorkspaceOps(auth, ws)
    FilePath(FileAuth(auth), ws.add("/").add("sub")).mkdir()
    _Tmp.write(auth, ws, "one.txt", "findme here\nnothing else\n")
    _Tmp.write(auth, ws, "two.txt", "also here\n")
    _Tmp.write(auth, ws, "sub/three.txt", "deep findme\n")

    let r: String val = ops.search("findme", ".")
    h.assert_true(r.contains("one.txt:1:"))
    h.assert_true(r.contains("sub/three.txt:1:"))
    h.assert_false(r.contains("two.txt"))

    let none: String val = ops.search("zzz-no-match", ".")
    h.assert_true(none.contains("no matches"))
