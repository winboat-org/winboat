import type { ChildProcess } from "node:child_process";
import { execFileAsync } from "./exec-helper";

const { spawn }: typeof import("node:child_process") = require("node:child_process");

/** How long a FreeRDP client gets to shut down after SIGTERM before it is force-killed */
const STOP_GRACE_MS = 2500;
/** How many bytes of stderr are kept per client, so failures can be logged */
const STDERR_LIMIT = 4096;

type ExitHandler = (code: number | null, signal: string | null, stderr: string) => void;

type RdpClient = {
    key: string;
    child: ChildProcess;
    stderr: string[];
    stderrLength: number;
};

export interface RdpLogger {
    info(message: string): void;
    warn(message: string): void;
    error(message: string): void;
}

/**
 * Keeps track of the FreeRDP clients WinBoat spawns.
 *
 * FreeRDP has no clean way of telling it "the machine you are showing is gone": when the Windows
 * VM is stopped/restarted or the client wedges itself (e.g. a hung audio/clipboard channel) the
 * process can stay alive forever, leaving a fullscreen window nobody can close. Since these
 * clients are children of the renderer, nothing else cleans them up either, so they end up
 * surviving for as long as the app is open.
 *
 * This manager owns the process lifecycle instead: every client is tracked by the app it shows,
 * a relaunch replaces the previous client for that app, and all clients can be reaped whenever
 * the container goes away or WinBoat quits.
 */
export class RdpProcessManager {
    #clients = new Map<string, RdpClient>();
    #logger: RdpLogger;

    constructor(logger: RdpLogger) {
        this.#logger = logger;
    }

    /** Whether a client for this app is currently spawned */
    has(key: string): boolean {
        const client = this.#clients.get(key);
        return client !== undefined && this.#isAlive(client.child);
    }

    /**
     * Spawns a FreeRDP client for `key`, first stopping a client that is already running for it.
     * @param key Identifies the app being shown, only one client per key can be alive
     * @param file The FreeRDP executable (or `flatpak`)
     * @param args Full argument list, including the installation's default arguments
     * @param onExit Called once the client exits on its own (not when it was stopped by us)
     * @returns The spawned client process
     */
    async start(key: string, file: string, args: string[], onExit?: ExitHandler): Promise<ChildProcess> {
        await this.stop(key, "it is being relaunched");

        // Detached so the client gets its own process group. FreeRDP may fork helpers (e.g. for
        // audio), and killing only the group leader would leave those helpers behind.
        const child = spawn(file, args, {
            detached: process.platform !== "win32",
            stdio: ["ignore", "pipe", "pipe"],
        });

        const client: RdpClient = { key, child, stderr: [], stderrLength: 0 };

        const collectStderr = (chunk: Buffer) => {
            if (client.stderrLength >= STDERR_LIMIT) return;
            const text = chunk.toString();
            client.stderr.push(text);
            client.stderrLength += text.length;
        };

        child.stderr?.on("data", collectStderr);
        child.on("error", (err: Error) => {
            this.#logger.error(`Failed to launch FreeRDP client for '${key}': ${err.message}`);
        });
        child.once("exit", (code, signal) => {
            // Only report exits that weren't caused by a {@link stop} call
            if (this.#clients.get(key) !== client) return;

            this.#clients.delete(key);
            onExit?.(code, signal, client.stderr.join(""));
        });

        this.#clients.set(key, client);
        return child;
    }

    /** Stops the client showing `key`, if any */
    async stop(key: string, reason: string): Promise<void> {
        const client = this.#clients.get(key);
        if (!client) return;

        this.#clients.delete(key);
        await this.#terminate(client, reason);
    }

    /** Stops every client, used when the VM goes away or WinBoat is closing */
    async stopAll(reason: string): Promise<void> {
        const clients = [...this.#clients.values()];
        this.#clients.clear();

        await Promise.all(clients.map(client => this.#terminate(client, reason)));
    }

    /**
     * Synchronously kills every client. Only meant for teardown paths like `beforeunload`,
     * where there is no time to wait for a graceful shutdown.
     */
    stopAllSync(reason: string): void {
        const clients = [...this.#clients.values()];
        this.#clients.clear();

        for (const client of clients) {
            if (!this.#isAlive(client.child)) continue;

            this.#logger.warn(`Force killing FreeRDP client for '${client.key}' because ${reason}`);
            this.#killGroup(client.child, "SIGKILL");
        }
    }

    /**
     * Kills FreeRDP clients that were left behind by a previous WinBoat run.
     *
     * An orphaned client is a process whose command line points at one of our RDP endpoints and
     * whose parent is gone (reparented to init), which is exactly what a crashed or force-quit
     * WinBoat leaves behind. Clients that are still supervised by a running app are never touched.
     * @param binaries Names of the FreeRDP executables (e.g. `xfreerdp3`, `xfreerdp`)
     * @returns How many orphaned clients were killed
     */
    async reapOrphanedClients(binaries: string[]): Promise<number> {
        if (process.platform === "win32" || binaries.length === 0) return 0;

        let psOutput: string;
        try {
            const { stdout } = await execFileAsync("ps", ["-eo", "pid=,ppid=,args="], { maxBuffer: 8 * 1024 * 1024 });
            psOutput = stdout;
        } catch (e) {
            this.#logger.warn("Could not list processes to look for orphaned FreeRDP clients");
            return 0;
        }

        const trackedPids = new Set([...this.#clients.values()].map(client => client.child.pid));
        const orphans: number[] = [];

        for (const line of psOutput.split("\n")) {
            const match = /^\s*(\d+)\s+(\d+)\s+(.*)$/.exec(line);
            if (!match) continue;

            const pid = Number(match[1]);
            const ppid = Number(match[2]);
            const commandLine = match[3];

            // Orphans are reparented to init; anything with a live parent is not ours to touch
            if (ppid !== 1 || pid === process.pid || trackedPids.has(pid)) continue;

            const executable = commandLine.trim().split(/\s+/)[0] ?? "";
            const name = executable.slice(executable.lastIndexOf("/") + 1);
            if (!binaries.some(binary => name === binary || name.startsWith(binary))) continue;

            // Only touch clients that talk to a local RDP endpoint, not someone's own remote session
            if (!commandLine.includes("/v:127.0.0.1") && !commandLine.includes("/v:localhost")) continue;

            orphans.push(pid);
        }

        for (const pid of orphans) {
            // Orphans normally lead their own process group, kill the group to also catch the
            // helpers the client may have forked before it was abandoned
            try {
                process.kill(-pid, "SIGKILL");
            } catch {
                try {
                    process.kill(pid, "SIGKILL");
                } catch (e) {
                    this.#logger.warn(`Could not kill orphaned FreeRDP client with pid ${pid}`);
                }
            }
        }

        if (orphans.length > 0) {
            this.#logger.warn(`Killed ${orphans.length} orphaned FreeRDP client(s) left over from a previous run`);
        }

        return orphans.length;
    }

    async #terminate(client: RdpClient, reason: string): Promise<void> {
        if (!this.#isAlive(client.child)) return;

        this.#logger.info(`Stopping FreeRDP client for '${client.key}' because ${reason}`);
        this.#killGroup(client.child, "SIGTERM");

        if (await this.#waitForExit(client.child, STOP_GRACE_MS)) return;

        // The client ignored SIGTERM (e.g. it is stuck in a busy loop), take it down the hard way
        this.#logger.warn(`FreeRDP client for '${client.key}' did not exit, killing it`);
        this.#killGroup(client.child, "SIGKILL");
        await this.#waitForExit(client.child, STOP_GRACE_MS);
    }

    #isAlive(child: ChildProcess): boolean {
        return child.pid !== undefined && child.exitCode === null && child.signalCode === null;
    }

    #killGroup(child: ChildProcess, signal: NodeJS.Signals): void {
        const pid = child.pid;
        if (pid === undefined) return;

        // Negative pid targets the whole process group, which also catches forked helpers
        if (process.platform !== "win32") {
            try {
                process.kill(-pid, signal);
                return;
            } catch {
                // Fall through to a regular kill, the group may already be gone
            }
        }

        try {
            child.kill(signal);
        } catch {
            // The process is already gone
        }
    }

    #waitForExit(child: ChildProcess, timeoutMs: number): Promise<boolean> {
        if (!this.#isAlive(child)) return Promise.resolve(true);

        return new Promise(resolve => {
            const timer = setTimeout(() => {
                child.off("exit", onExit);
                resolve(!this.#isAlive(child));
            }, timeoutMs);

            const onExit = () => {
                clearTimeout(timer);
                resolve(true);
            };

            child.once("exit", onExit);
        });
    }
}
