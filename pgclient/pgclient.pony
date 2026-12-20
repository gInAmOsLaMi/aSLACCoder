"""
Public API for ponypq: Linux PostgreSQL client work through direct libpq FFI.
Nonblocking connect, query and cancel only. No psql CLI, no subprocesses.
"""

use driver = "_driver"

type ConnStatus is driver.ConnStatus
type PollStatus is driver.PollStatus
type ResultStatus is driver.ResultStatus
type ResultRow is driver.ResultRow
type QueryResult is driver.QueryResult
type PqConnection is driver.PqConnection
type ConnectCallback is driver.ConnectCallback
type QueryCallback is driver.QueryCallback
type ErrorCallback is driver.ErrorCallback