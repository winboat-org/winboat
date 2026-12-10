/**
 * Opens further RemoteApps in an already running FreeRDP client. A client started with
 * `/app:command-pipe` listens on a named pipe, and starts whatever is written to it in its own session.
 * Starting a second client instead would disconnect the first.
 */
const crypto: typeof import("crypto") = require("node:crypto");
const fs: typeof import("fs") = require("node:fs");
const path: typeof import("path") = require("node:path");

/** The client reads at most this much, and parses one message per read */
const MAX_MESSAGE_BYTES = 1024;
/** Gives the client time to read one message before the next one arrives */
const WRITE_SPACING_MS = 500;
const CLIENT_POLL_MS = 200;
const CLIENT_START_TIMEOUT_MS = 30_000;
/** Arguments that point a launch somewhere other than the shared session */
const CONNECTION_ARG = /^(\/|--)(u|v|port|d|server-name)[:=]/;

const sleep = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms));

/** The launch in progress, if any. Launches take turns so that only one of them starts a client. */
let pending: Promise<void> | null = null;

/**
 * The pipe FreeRDP creates for a connection. Its name is derived from the connection settings
 * (host, user, port and two settings WinBoat leaves at zero).
 */
export function railPipePath(runtimeDir: string, host: string, username: string, port: number): string {
    const numbers = Buffer.alloc(12);
    numbers.writeUInt32LE(port, 0);
    const hash = crypto.createHash("sha256").update(host).update(username).update(numbers).digest("hex");
    return path.join(runtimeDir, `freerdp-rail-v1-${hash.toUpperCase()}.fifo`);
}

/**
 * The message that asks a running client to start a program, or null if it is too long to send
 */
export function railLaunchMessage(program: string, args: string): Buffer | null {
    // The quotes match what `/app:cmd:"..."` passes to Windows
    const message = Buffer.from(JSON.stringify({ flags: 0, program, arguments: `"${args}"`, workingdir: "" }));
    return message.length < MAX_MESSAGE_BYTES ? message : null;
}

export function changesConnection(userArgs: string[]): boolean {
    return userArgs.some(arg => CONNECTION_ARG.test(arg.trim()));
}

/** Opens the pipe for writing, which only succeeds while a client is reading it */
function withClientPipe(pipePath: string, use: (fd: number) => void): boolean {
    try {
        const fd = fs.openSync(pipePath, fs.constants.O_WRONLY | fs.constants.O_NONBLOCK);
        try {
            use(fd);
        } finally {
            fs.closeSync(fd);
        }
        return true;
    } catch {
        return false;
    }
}

/**
 * Sends the message to the client listening on the pipe. If there is none, calls `startClient` instead,
 * and settles when that client exits.
 */
export async function launchInSharedSession(
    pipePath: string,
    message: Buffer,
    startClient: () => Promise<unknown>,
): Promise<void> {
    while (pending) await pending;

    let release = () => {};
    pending = new Promise<void>(resolve => (release = resolve));
    const endTurn = () => {
        pending = null;
        release();
    };

    if (withClientPipe(pipePath, fd => fs.writeSync(fd, message))) {
        await sleep(WRITE_SPACING_MS);
        endTurn();
        return;
    }

    let client: Promise<unknown>;
    try {
        client = startClient();
        let exited = false;
        const onExit = () => (exited = true);
        client.then(onExit, onExit);

        // Hold the other launches back until this client can take them
        const deadline = Date.now() + CLIENT_START_TIMEOUT_MS;
        while (!exited && !withClientPipe(pipePath, () => {}) && Date.now() < deadline) {
            await sleep(CLIENT_POLL_MS);
        }
    } finally {
        endTurn();
    }
    await client;
}
