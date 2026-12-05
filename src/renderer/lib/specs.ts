import { getFreeRDP } from "../utils/getFreeRDP";
import { ContainerSpecs } from "./containers/common";
import { MIN_HOST_RAM_GB } from "./constants";
const fs: typeof import("fs") = require("node:fs");
const { exec }: typeof import("child_process") = require("node:child_process");
const { promisify }: typeof import("util") = require("node:util");
const execAsync = promisify(exec);

export function satisfiesPrequisites(specs: Specs, containerSpecs?: ContainerSpecs) {
    return (
        containerSpecs &&
        Object.values(containerSpecs).every(x => x) &&
        specs.freeRDP3Installed &&
        specs.kvmEnabled &&
        specs.ramGB >= MIN_HOST_RAM_GB &&
        specs.cpuCores >= 2
    );
}

/** Minimum/maximum values Windows is allowed to be given by a recommendation */
const RECOMMENDED_CPU_CORES = { min: 2, max: 16 };
const RECOMMENDED_RAM_GB = { min: 4, max: 32 };

/**
 * Suggests how much of the host should be handed to the Windows VM.
 *
 * The setup screen starts at two cores and four gigabytes regardless of the machine, which leaves a
 * lot of performance on the table on bigger systems and is uncomfortably tight on small ones.
 * Half of the machine is a good compromise: it leaves the host responsive while giving Windows
 * enough headroom, and the caps keep a 64 core workstation from handing out something no desktop
 * workload can use.
 * @param specs Detected host specs
 * @param memoryInfo Current memory usage of the host
 */
export function getRecommendedResources(specs: Specs, memoryInfo: MemoryInfo) {
    const clamp = (value: number, min: number, max: number) => Math.min(Math.max(value, min), max);

    // Never recommend more RAM than is currently unused, otherwise the container might OOM
    const usableRamGB = Math.min(specs.ramGB, memoryInfo.availableGB);

    return {
        cpuCores: clamp(Math.floor(specs.cpuCores / 2), RECOMMENDED_CPU_CORES.min, RECOMMENDED_CPU_CORES.max),
        ramGB: clamp(Math.floor(usableRamGB / 2), RECOMMENDED_RAM_GB.min, RECOMMENDED_RAM_GB.max),
    };
}

export const defaultSpecs: Specs = {
    cpuCores: 0,
    ramGB: 0,
    kvmEnabled: false,
    freeRDP3Installed: false,
};

export async function getSpecs() {
    const specs: Specs = { ...defaultSpecs };

    // Physical CPU cores check
    try {
        const res = (await execAsync('lscpu -p | egrep -v "^#" | sort -u -t, -k 2,4 | wc -l')).stdout;
        specs.cpuCores = Number.parseInt(res.trim(), 10);
    } catch (e) {
        console.error("Error getting CPU cores:", e);
    }

    // TODO: These commands might silently fail
    // But if they do, it means something wasn't right to begin with
    try {
        const memoryInfo = await getMemoryInfo();
        specs.ramGB = memoryInfo.totalGB;
    } catch (e) {
        console.error("Error reading /proc/meminfo:", e);
    }

    // KVM check
    try {
        const cpuInfo = fs.readFileSync("/proc/cpuinfo", "utf8");
        if ((cpuInfo.includes("vmx") || cpuInfo.includes("svm")) && fs.existsSync("/dev/kvm")) {
            specs.kvmEnabled = true;
        }
    } catch (e) {
        console.error("Error reading /proc/cpuinfo or checking /dev/kvm:", e);
    }

    // FreeRDP 3.x.x check (including Flatpak)
    try {
        const freeRDPBin = await getFreeRDP();
        specs.freeRDP3Installed = !!freeRDPBin;
    } catch (e) {
        console.error("Error checking FreeRDP 3.x.x installation (most likely not installed):", e);
    }

    console.log("Specs:", specs);
    return specs;
}

export type MemoryInfo = {
    totalGB: number;
    availableGB: number;
};

export async function getMemoryInfo() {
    try {
        const memoryInfo: MemoryInfo = {
            totalGB: 0,
            availableGB: 0,
        };
        const memInfo = fs.readFileSync("/proc/meminfo", "utf8");
        const totalMemLine = memInfo.split("\n").find(line => line.startsWith("MemTotal"));
        const availableMemLine = memInfo.split("\n").find(line => line.startsWith("MemAvailable"));
        if (totalMemLine) {
            memoryInfo.totalGB = Math.round((Number.parseInt(totalMemLine.split(/\s+/)[1]) / 1024 / 1024) * 100) / 100;
        }

        if (availableMemLine) {
            memoryInfo.availableGB =
                Math.round((Number.parseInt(availableMemLine.split(/\s+/)[1]) / 1024 / 1024) * 100) / 100;
        }

        return memoryInfo;
    } catch (e) {
        console.error("Error reading /proc/meminfo:", e);
        throw e;
    }
}
