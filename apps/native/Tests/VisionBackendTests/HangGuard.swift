import Darwin
import Testing

/// Whether the ThreadSanitizer runtime is loaded, detected through its initialization symbol
/// searched across every loaded image: the test bundle, not the host executable, links it.
/// Darwin's `RTLD_DEFAULT` is a C macro Swift does not import; its value is `(void *)-2`.
let threadSanitizerIsActive = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil

/// A test's hang guard. The suites run in parallel inside one process, where a test waits for a
/// pool thread behind the synchronous database tests: 70 s on the CI runner, and minutes with the
/// ThreadSanitizer. The limit has to end a test that hangs, not one that waits, so it is five
/// times the given minutes, and ten times with the ThreadSanitizer.
func hangGuard(minutes: Int) -> TimeLimitTrait.Duration {
    .minutes(minutes * (threadSanitizerIsActive ? 10 : 5))
}
