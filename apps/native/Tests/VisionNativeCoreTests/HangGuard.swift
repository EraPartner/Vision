import Darwin
import Testing

/// Whether the ThreadSanitizer runtime is loaded, detected through its initialization symbol
/// searched across every loaded image: the test bundle, not the host executable, links it.
/// Darwin's `RTLD_DEFAULT` is a C macro Swift does not import; its value is `(void *)-2`.
let threadSanitizerIsActive = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil

/// A test's hang guard. The ThreadSanitizer CI job runs the package's suites in parallel
/// inside one instrumented process, where a test waits minutes for a thread, so the bound is
/// ten times longer there; uninstrumented runs keep the given limit.
func hangGuard(minutes: Int) -> TimeLimitTrait.Duration {
    .minutes(threadSanitizerIsActive ? minutes * 10 : minutes)
}
