#[tokio::main]
async fn main() {
    let passed = friday_updater::selftest::run_selftest().await;
    println!("SELFTEST {} updater", if passed { "PASS" } else { "FAIL" });
    std::process::exit(i32::from(!passed));
}
