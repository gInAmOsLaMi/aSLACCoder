// Shared C FFI declarations. Declared once here so every file in the
// package can use them without ambiguity.

use @pony_os_stderr[Pointer[U8]]()
use @fprintf[I32](stream: Pointer[U8] tag, fmt: Pointer[U8] tag, ...)
use @exit[None](status: I32)
