# Runtime selection and maintenance

For issue #59, maintainers review official upstream releases at every stable
Rust release and before each Dock release. Check each published architecture,
record the chosen versions in the change and retain the prior selection if a
required binary or compatible patch is missing. Use the existing native image
suites and compare each changed executable with its manifest entry.

Pin the dated Rust stable channel in both Rust variants and Android NDK.
Polyglot inherits Debian Rust. The date preserves the stable channel name and
permits rebuilding after the next stable release. Pin Cargo utilities and review
all eight coverage archive digests together.

Use exact Node LTS image tags with bundled npm, exact Deno LTS versions, and
exact Astral image tags. Keep Android SDK, NDK and CMake versions explicit.
Select Python and pip through Debian trixie and Java 17 through the signed
Temurin repository. Package repositories rotate patch versions. Requiring old
package revisions would make routine rebuilds depend on retired packages. Record
the resolved versions and use the published digest for repeatable deployment. A
clean rebuild may resolve different distribution packages.

For the December 2026 refresh, retain glab, Prim, Hadolint and Debian shfmt
until an eligible patch is available. Keep Harper 2 until its major upgrade
passes compatibility checks. Keep the current pages tools to preserve the tested
mdBook integration. Alpine shfmt follows the distribution package.
