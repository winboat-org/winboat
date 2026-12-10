import { execFileAsync, stringifyExecFile } from "../lib/exec-helper";

const process: typeof import("process") = require("node:process");

type Version = [number, number, number];
type Env = Record<string, string | undefined>;

/** The first release whose SDL client can show RemoteApp windows */
const SDL_REMOTEAPP_VERSION: Version = [3, 32, 0];
/** The first release that accepts further RemoteApp launches over a pipe (`/app:command-pipe`) */
const COMMAND_PIPE_VERSION: Version = [3, 34, 0];

export class FreeRDPInstallation {
    file: string;
    defaultArgs: string[];
    kind: "x11" | "sdl";
    env: Record<string, string>;
    /** Filled in by {@link getFreeRDP} */
    version: Version | null = null;

    constructor(file: string, defaultArgs: string[] = [], kind: "x11" | "sdl" = "x11") {
        this.file = file;
        this.defaultArgs = defaultArgs;
        this.kind = kind;
        // Some SDL builds default to X11 even on Wayland
        this.env = kind === "sdl" ? { SDL_VIDEODRIVER: "wayland" } : {};
    }

    exec(args: string[]): Promise<{
        stdout: string;
        stderr: string;
    }> {
        return execFileAsync(this.file, this.defaultArgs.concat(args), {
            env: { ...process.env, ...this.env },
            // A client can stay open for days, and overflowing the default buffer would kill it
            maxBuffer: Infinity,
        });
    }

    stringifyExec(args: string[]): string {
        return stringifyExecFile(this.file, this.defaultArgs.concat(args));
    }
}

/**
 * Returns the FreeRDP commands to try, most preferred first
 */
export function freeRDPCandidates(env: Env): FreeRDPInstallation[] {
    const x11 = [
        new FreeRDPInstallation("xfreerdp3"),
        new FreeRDPInstallation("xfreerdp"),
        new FreeRDPInstallation("flatpak", ["run", "--command=xfreerdp", "com.freerdp.FreeRDP"]),
    ];
    if (!env.WAYLAND_DISPLAY) return x11;

    // The SDL client's name depends on how the distribution built it
    const sdl = ["sdl-freerdp3", "sdl-freerdp", "sdl3-freerdp3", "sdl3-freerdp"].map(
        name => new FreeRDPInstallation(name, [], "sdl"),
    );
    const flatpakSdl = new FreeRDPInstallation(
        "flatpak",
        ["run", "--env=SDL_VIDEODRIVER=wayland", "--command=sdl-freerdp", "com.freerdp.FreeRDP"],
        "sdl",
    );
    return [...sdl, flatpakSdl, ...x11];
}

export function parseFreeRDPVersion(output: string): Version | null {
    const match = /version (\d+)\.(\d+)\.(\d+)/.exec(output);
    return match ? [Number(match[1]), Number(match[2]), Number(match[3])] : null;
}

function isAtLeast(version: Version | null, minimum: Version): boolean {
    if (!version) return false;
    for (let i = 0; i < minimum.length; i++) {
        if (version[i] !== minimum[i]) return version[i] > minimum[i];
    }
    return true;
}

/**
 * Whether further apps can be opened in this client's running session. `xfreerdp` is left out because it
 * gives every window the first app's `/wm-class`, and Flatpak because its pipe stays inside the sandbox.
 */
export function supportsSharedSession(installation: FreeRDPInstallation): boolean {
    return (
        installation.kind === "sdl" &&
        installation.file !== "flatpak" &&
        isAtLeast(installation.version, COMMAND_PIPE_VERSION)
    );
}

/**
 * Returns the correct FreeRDP 3.x.x command available on the system or null
 */
export async function getFreeRDP(
    env: Env = process.env,
    probe = async (installation: FreeRDPInstallation, args: string[]) => (await installation.exec(args)).stdout,
) {
    const VERSION_3_STRING = "version 3.";
    for (const installation of freeRDPCandidates(env)) {
        try {
            const output = await probe(installation, ["--version"]);
            if (!output.includes(VERSION_3_STRING)) continue;
            installation.version = parseFreeRDPVersion(output);

            if (installation.kind === "sdl") {
                if (!isAtLeast(installation.version, SDL_REMOTEAPP_VERSION)) continue;
                // The SDL2 client can share the binary name, but has no RemoteApp support
                const buildConfig = await probe(installation, ["/buildconfig"]);
                if (buildConfig.includes("WITH_CLIENT_SDL3=OFF")) continue;
            }
            return installation;
        } catch {}
    }
    return null;
}
