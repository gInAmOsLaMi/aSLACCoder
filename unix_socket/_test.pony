use "pony_test"
use driver_test = "_driver"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    driver_test.Main.make().tests(test)
    test(_TestSocketTypeCapability)
    test(_TestSocketLifecycleCapability)