use std::process::ExitCode;

use friday_cloud::{SealedCloud, SealedService};

#[tokio::main]
async fn main() -> ExitCode {
    let services = vec![
        SealedService::default_gateway(),
        SealedService::default_context(),
    ];

    let cloud = match SealedCloud::new(services.clone()) {
        Ok(cloud) => cloud,
        Err(err) => {
            println!("PROBE FAIL sealed init {err}");
            return ExitCode::FAILURE;
        }
    };

    let mut all_passed = true;

    for service in &services {
        let host = service.base().host_str().unwrap_or("unknown");
        match probe_service(&cloud, service).await {
            Ok(digest) => println!("PROBE PASS sealed {host} digest={digest}"),
            Err(reason) => {
                println!("PROBE FAIL sealed {host} {reason}");
                all_passed = false;
            }
        }
    }

    if all_passed {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

async fn probe_service(cloud: &SealedCloud, service: &SealedService) -> Result<String, String> {
    let attested = cloud
        .attest(service.base())
        .await
        .map_err(|err| err.to_string())?;

    if attested.public_key().is_some() {
        let _wrapped = cloud
            .wrap(&[0x42; 32], &attested)
            .map_err(|err| err.to_string())?;
    }

    let health_url = service
        .base()
        .join("health")
        .map_err(|err| err.to_string())?;
    let response = cloud
        .client()
        .get(health_url)
        .send()
        .await
        .map_err(|err| format!("pinned health request failed: {err}"))?;

    if !response.status().is_success() {
        return Err(format!(
            "health returned HTTP {}",
            response.status().as_u16()
        ));
    }

    Ok(attested.digest().to_owned())
}
