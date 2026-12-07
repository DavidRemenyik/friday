use std::collections::BTreeMap;
use std::future::Future;
use std::io::Write;
use std::pin::Pin;
use std::sync::Arc;

use crate::account;
use crate::agent;
use crate::files;
use crate::guide;
use crate::home::FridayHome;
use crate::log::Log;
use crate::memory;
use crate::plugins;
use crate::provider;
use crate::secrets;
use crate::settings::{Settings, parse_cli_overrides};

pub type SelftestFuture = Pin<Box<dyn Future<Output = bool> + Send>>;
pub type SelftestFn = fn(SelftestContext) -> SelftestFuture;

#[derive(Debug, Clone)]
pub struct SelftestContext {
    pub home: FridayHome,
    pub settings: Arc<Settings>,
    pub args: Vec<String>,
}

pub struct Registry {
    entries: BTreeMap<&'static str, SelftestFn>,
}

impl std::fmt::Debug for Registry {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Registry")
            .field("names", &self.names())
            .finish()
    }
}

impl Default for Registry {
    fn default() -> Self {
        Self::with_builtins()
    }
}

impl Registry {
    pub fn new() -> Self {
        Self {
            entries: BTreeMap::new(),
        }
    }

    pub fn with_builtins() -> Self {
        let mut registry = Self::new();
        registry.register("files", |_| Box::pin(async { files::selftest() }));
        registry.register("guide", |_| Box::pin(async { guide::selftest() }));
        registry.register("memory", |_| Box::pin(memory::selftest()));
        registry.register("memory-dream", |ctx| {
            Box::pin(async move { memory::dream_selftest(ctx.home.path()).await })
        });
        registry.register("sealed", |_| Box::pin(account::sealed_selftest()));
        registry.register("secrets", |ctx| {
            Box::pin(async move { secrets::selftest(&ctx.home) })
        });
        registry.register("provider", |ctx| {
            Box::pin(async move { provider::provider_selftest(&ctx.home, &ctx.settings).await })
        });
        registry.register("local-routing", |ctx| {
            Box::pin(async move { provider::local_routing_selftest(&ctx.home).await })
        });
        registry.register("plugins", |ctx| {
            Box::pin(async move { plugins::plugins_selftest(&ctx.home, &ctx.settings).await })
        });
        registry.register("plugins-store", |ctx| {
            Box::pin(async move { plugins::plugins_store_selftest(&ctx.home, &ctx.settings).await })
        });
        registry.register("live", |ctx| Box::pin(crate::voice::selftest(ctx.home)));
        registry.register("end-mid-turn", |ctx| {
            Box::pin(agent::selftest::end_mid_turn(ctx.home))
        });
        registry.register("idle", |ctx| Box::pin(agent::selftest::idle(ctx.home)));
        registry.register("noise", |ctx| Box::pin(agent::selftest::noise(ctx.home)));
        registry.register("open-talk", |ctx| {
            Box::pin(agent::selftest::open_talk(ctx.home))
        });
        registry.register("push-to-talk", |ctx| {
            Box::pin(agent::selftest::push_to_talk(ctx.home))
        });
        registry.register("refusal", |_| {
            Box::pin(async { agent::selftest::refusal() })
        });
        registry.register("talk-over", |ctx| {
            Box::pin(agent::selftest::talk_over(ctx.home))
        });
        registry.register("updater", |_| {
            Box::pin(friday_updater::selftest::run_selftest())
        });
        registry.register("voice", |ctx| Box::pin(agent::selftest::voice(ctx.home)));
        registry.register("talk-gestures", |_| {
            Box::pin(crate::talk::selftest::gestures())
        });
        registry.register("wake", |ctx| {
            Box::pin(async move { crate::talk::selftest::wake(&ctx.settings, &ctx.args).await })
        });
        registry
    }

    pub fn register(&mut self, name: &'static str, func: SelftestFn) {
        self.entries.insert(name, func);
    }

    pub fn names(&self) -> Vec<&'static str> {
        self.entries.keys().copied().collect()
    }

    pub async fn run_to_writer<W: Write>(
        &self,
        name: &str,
        args: &[String],
        home_override: Option<&str>,
        out: &mut W,
    ) -> i32 {
        let Some(&test_fn) = self.entries.get(name) else {
            let known = self.names().join(", ");
            write_line(out, &format!("Unknown selftest '{name}'. Known: {known}"));
            return 2;
        };
        let Some(scratch) = home_override.filter(|s| !s.is_empty()) else {
            eprintln!(
                "Refusing to run selftest '{name}': FRIDAY_HOME must be set to a scratch folder."
            );
            write_line(out, &format!("SELFTEST FAIL {name}"));
            return 1;
        };
        let home = match FridayHome::resolve_with(Some(scratch), None) {
            Ok(home) => home,
            Err(err) => {
                eprintln!("selftest '{name}' failed to prepare FRIDAY_HOME: {err}");
                write_line(out, &format!("SELFTEST FAIL {name}"));
                return 1;
            }
        };
        Log::init(&home);
        let overrides = parse_cli_overrides(args);
        let settings = match Settings::load(&home, overrides) {
            Ok(settings) => Arc::new(settings),
            Err(err) => {
                eprintln!("selftest '{name}' failed to load settings: {err}");
                write_line(out, &format!("SELFTEST FAIL {name}"));
                return 1;
            }
        };
        let ctx = SelftestContext {
            home,
            settings,
            args: args.to_vec(),
        };
        let passed = test_fn(ctx).await;
        write_line(
            out,
            &format!("SELFTEST {} {name}", if passed { "PASS" } else { "FAIL" }),
        );
        i32::from(!passed)
    }

    pub async fn run(&self, name: &str, args: &[String]) -> i32 {
        let env_home = crate::env::Env::home();
        let mut stdout = std::io::stdout();
        self.run_to_writer(name, args, env_home.as_deref(), &mut stdout)
            .await
    }
}

fn write_line<W: Write>(out: &mut W, line: &str) {
    let _written = writeln!(out, "{line}").ok();
}
