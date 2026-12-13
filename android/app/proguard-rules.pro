# R8 rules for the release build. Flutter's Gradle plugin adds this file to
# the release build type whenever it exists (FlutterPlugin.kt), alongside its
# own flutter_proguard_rules.pro.

# rustls-platform-verifier: the Rust core (native/linthra_core/src/http/)
# verifies every HTTPS certificate by calling
# org.rustls.platformverifier.CertificateVerifier over JNI. R8 cannot see JNI
# calls, so without this rule it strips the whole package as dead code and
# every HTTPS server fails certificate verification in release builds while
# debug builds (not shrunk) work. Upstream ships this rule as the AAR's
# consumer rule; the Kotlin is vendored here instead, so the rule has to be
# too. The rule is the one rustls-platform-verifier's README gives.
-keep, includedescriptorclasses class org.rustls.platformverifier.** { *; }
