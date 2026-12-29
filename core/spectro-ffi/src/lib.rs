//! The foreign interface and device adapter.

uniffi::setup_scaffolding!();

/// Identifies the core actually linked into the shell, rather than the app bundle.
#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_owned()
}

// Exported through UniFFI so linking the test bindings keeps this detectable marker.
#[cfg(feature = "test-controls")]
#[uniffi::export]
pub fn spectro_test_controls_marker() -> bool {
    true
}

#[cfg(test)]
mod tests {
    #[test]
    fn build_uses_the_macos_15_deployment_baseline() {
        // Keep core builds aligned with the shell's minimum supported macOS version.
        assert_eq!(env!("MACOSX_DEPLOYMENT_TARGET"), "15.0");
    }
}

mod boundary;
