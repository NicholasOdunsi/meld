import type { CommandResult, CommandRunner } from "../launchd/command-runner";

const SECURITY = "/usr/bin/security";
const SERVICE = "com.meld.agent";
const ITEM_NOT_FOUND = 44;
const OPENROUTER_KEY_PATTERN = /^sk-or-[A-Za-z0-9_-]{16,}$/;
export const OPENROUTER_KEY_ACCOUNT = "provider-key.openrouter";

/**
 * Holds the OpenRouter key in the login Keychain. Errors name only the
 * operation and exit code, never the key or `security`'s output.
 */
export class ProviderKeyStore {
  constructor(private readonly runner: CommandRunner) {}

  /** The stored key, or undefined when none is saved. Any other failure throws. */
  async read(): Promise<string | undefined> {
    const result = await this.run("read", ["find-generic-password", "-s", SERVICE, "-a", OPENROUTER_KEY_ACCOUNT, "-w"]);
    if (result.code === ITEM_NOT_FOUND) return undefined;
    return result.stdout.trim() || undefined;
  }

  async save(key: string): Promise<void> {
    if (!OPENROUTER_KEY_PATTERN.test(key)) throw new Error("That doesn't look like an OpenRouter key.");
    // The interactive security tool accepts one command on stdin and returns
    // its status at EOF. The validated key alphabet contains no metacharacters.
    const command = `add-generic-password -U -s ${SERVICE} -a ${OPENROUTER_KEY_ACCOUNT} -w ${key}\n`;
    await this.run("save", ["-i"], [0], command);
  }

  async clear(): Promise<void> {
    await this.run("clear", ["delete-generic-password", "-s", SERVICE, "-a", OPENROUTER_KEY_ACCOUNT]);
  }

  private async run(operation: string, args: string[], accepted: number[] = [0, ITEM_NOT_FOUND], stdin?: string): Promise<CommandResult> {
    let result: CommandResult;
    try {
      result = stdin === undefined
        ? await this.runner.run(SECURITY, args)
        : await this.runner.run(SECURITY, args, { stdin });
    } catch {
      throw new Error(`Keychain ${operation} failed.`);
    }
    if (!accepted.includes(result.code)) throw new Error(`Keychain ${operation} failed with exit code ${result.code}.`);
    return result;
  }
}
