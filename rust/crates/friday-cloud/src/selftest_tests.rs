use crate::selftest::hermetic_checks;

#[tokio::test(flavor = "current_thread")]
async fn hermetic_checks_pass_on_current_thread_runtime() {
    let results = hermetic_checks().await;
    assert_eq!(results.len(), 4);
    for (name, passed) in results {
        assert!(
            passed,
            "expected hermetic check to pass on current_thread: {name}"
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn hermetic_checks_pass_on_multi_thread_runtime() {
    let results = hermetic_checks().await;
    assert_eq!(results.len(), 4);
    for (name, passed) in results {
        assert!(
            passed,
            "expected hermetic check to pass on multi_thread: {name}"
        );
    }
}
