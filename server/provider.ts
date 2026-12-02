import { Sandbox } from "e2b";
import type { Box, BoxSource } from "./cloud";
import { parseTurn } from "./cloud";

const quote = (arg: string) => `'${arg.replace(/'/g, "'\\''")}'`;

export class E2BBox implements Box {
  readonly id: string;
  private sandbox?: Sandbox;
  private readonly project = "/home/user/project";
  private readonly apiKey: string;
  private readonly template?: string;
  private readonly bin: string;
  private readonly home: string;

  constructor(id: string, opts: { apiKey: string; template?: string; bin?: string; home?: string }) {
    this.id = id;
    this.apiKey = opts.apiKey;
    this.template = opts.template;
    this.bin = opts.bin ?? "/opt/friday-desktop/apps/server/dist/bin.mjs";
    this.home = opts.home ?? "/home/user/.friday-desktop";
  }

  async provision() {
    this.sandbox = this.template
      ? await Sandbox.create(this.template, { apiKey: this.apiKey })
      : await Sandbox.create({ apiKey: this.apiKey });
    await this.sandbox.commands.run(`mkdir -p ${quote(this.project)}`);
  }

  async seed(source: BoxSource) {
    const box = this.require();
    if (source.repo?.url) {
      const args = ["git", "clone", "--depth", "1", ...(source.repo.branch ? ["--branch", source.repo.branch] : []), source.repo.url, this.project].map(quote).join(" ");
      await box.commands.run(args);
    } else if (source.tarGz && source.tarGz.byteLength > 0) {
      await box.files.write("/tmp/friday-up.tgz", source.tarGz);
      await box.commands.run(`tar xzf /tmp/friday-up.tgz -C ${quote(this.project)}`);
    }
    return this.project;
  }

  async thread(args: string[]) {
    const box = this.require();
    const cmd = ["node", this.bin, "thread", ...args, "--wait", "--json"].map(quote).join(" ");
    const result = await box.commands.run(cmd, { cwd: this.project, envs: { T3CODE_HOME: this.home }, timeoutMs: 6 * 3600 * 1000 });
    return parseTurn(result.stdout ?? "", result.stderr ?? "");
  }

  async download() {
    const box = this.require();
    await box.commands.run(`tar czf /tmp/friday-down.tgz -C ${quote(this.project)} .`);
    const data = await box.files.read("/tmp/friday-down.tgz", { format: "bytes" });
    return data instanceof Uint8Array ? data : new Uint8Array(data as ArrayBufferLike);
  }

  async dispose() {
    await this.sandbox?.kill();
    this.sandbox = undefined;
  }

  private require() {
    if (!this.sandbox) throw new Error("Box not provisioned");
    return this.sandbox;
  }
}
