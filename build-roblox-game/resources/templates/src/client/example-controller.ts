import { KnitClient as Knit } from "@rbxts/knit";
import Logger from "shared/utils/logger";
import type { ExampleState } from "server/example-service";

export const ExampleController = Knit.CreateController({
    Name: "ExampleController",

    states: new Map<string, ExampleState>(),

    KnitInit() {
        Logger.info("ExampleController initialized");
    },

    KnitStart() {
        Logger.info("ExampleController started");
        // Do not connect RemoteSignals here; they may not exist yet.
    },

    ConnectRemoteSignals() {
        const ExampleService = Knit.GetService("ExampleService");

        ExampleService.ExampleStateUpdate.Connect((id: string, state: ExampleState) => {
            this.states.set(id, state);
            Logger.debug(`Received state update for ${id}`);
        });
    },

    RequestExample(id: string, value: number) {
        const ExampleService = Knit.GetService("ExampleService");
        const [ok, result] = pcall(() => ExampleService.RequestExample(id, value));
        if (!ok) {
            Logger.warn(`ExampleService.RequestExample failed: ${tostring(result)}`);
            return { ok: false, error: tostring(result) };
        }
        return result;
    },
});
