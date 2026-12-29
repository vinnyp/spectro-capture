//! The foreign interface and device adapter.

#[cfg(test)]
mod tests {
    #[test]
    fn build_uses_the_macos_15_deployment_baseline() {
        // Keep core builds aligned with the shell's minimum supported macOS version.
        assert_eq!(env!("MACOSX_DEPLOYMENT_TARGET"), "15.0");
    }
}
