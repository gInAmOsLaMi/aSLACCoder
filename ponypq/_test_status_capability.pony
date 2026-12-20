use "pony_test"

// Capability demo: the status enums a caller reads from a connection and a
// query result. Checks the constant values and the success predicate.
class \nodoc\ iso _TestStatusCapability is UnitTest
  fun name(): String => "ponypq/status_capability"

  fun apply(h: TestHelper) =>
    // Connection status constants.
    h.assert_eq[I32](0, ConnStatus.ok(), "OK is 0")
    h.assert_eq[I32](1, ConnStatus.bad(), "BAD is 1")
    h.assert_eq[String]("OK", ConnStatus.name(ConnStatus.ok()), "OK name")
    h.assert_eq[String]("BAD", ConnStatus.name(ConnStatus.bad()), "BAD name")

    // Polling status constants.
    h.assert_eq[I32](0, PollStatus.failed(), "FAILED is 0")
    h.assert_eq[I32](3, PollStatus.ok(), "OK is 3")

    // Result status constants and the success predicate.
    h.assert_true(
      ResultStatus.is_success(ResultStatus.command_ok()),
      "command_ok is success")
    h.assert_true(
      ResultStatus.is_success(ResultStatus.tuples_ok()),
      "tuples_ok is success")
    h.assert_false(
      ResultStatus.is_success(ResultStatus.fatal_error()),
      "fatal_error is not success")

    h.complete(true)