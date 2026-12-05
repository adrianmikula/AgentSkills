import { RunService } from "@rbxts/services";

type LogLevel = "debug" | "info" | "warn" | "error";

const logLevels: Record<LogLevel, number> = {
    debug: 1,
    info: 2,
    warn: 3,
    error: 4,
};

const isDevelopment = RunService.IsStudio();
let currentLevel = isDevelopment ? logLevels.debug : logLevels.warn;

function log(level: LogLevel, message: string): void {
    if (logLevels[level] < currentLevel) return;

    const timestamp = DateTime.now().FormatLocalTime("HH:mm:ss", "en-us");
    const prefix = `[${timestamp}] [${string.upper(level)}]`;
    const formatted = `${prefix} ${message}`;

    if (level === "warn" || level === "error") {
        warn(formatted);
    } else {
        print(formatted);
    }
}

const Logger = {
    debug(message: string): void {
        log("debug", message);
    },
    info(message: string): void {
        log("info", message);
    },
    warn(message: string): void {
        log("warn", message);
    },
    error(message: string): void {
        log("error", message);
    },
    setLevel(level: LogLevel): void {
        currentLevel = logLevels[level];
    },
};

export = Logger;
