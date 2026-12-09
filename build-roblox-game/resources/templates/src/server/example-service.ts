import { KnitServer as Knit, RemoteSignal } from "@rbxts/knit";
import { Players } from "@rbxts/services";
import Logger from "shared/utils/logger";

declare const script: Instance;

export interface ExampleState {
    id: string;
    value: number;
    revision: number;
}

const ExampleServiceObj = Knit.CreateService({
    Name: "ExampleService",

    states: new Map<string, ExampleState>(),
    nextRevision: 0,

    Client: {
        ExampleStateUpdate: new RemoteSignal<(id: string, state: ExampleState) => void>(),

        RequestExample(player: Player, id: string, value: number): { ok: boolean; error?: string } {
            const self = ExampleServiceObj as unknown as {
                HandleRequest: (self: unknown, player: Player, id: string, value: number) => { ok: boolean; error?: string };
            };
            return self.HandleRequest(ExampleServiceObj, player, id, value);
        },
    },

    KnitInit() {
        // Synchronous setup only. Do not yield here.
        Logger.info("ExampleService initialized");
    },

    KnitStart() {
        Logger.info("ExampleService started");

        Players.PlayerAdded.Connect((player) => {
            Logger.debug(`Player joined: ${player.Name}`);
        });

        // Move yielding or long-running work into spawned tasks.
        task.spawn(() => {
            // await slow initialization here
        });
    },

    HandleRequest(player: Player, id: string, value: number): { ok: boolean; error?: string } {
        if (!id || id.size() === 0) {
            return { ok: false, error: "invalid id" };
        }
        if (value < 0 || value > 100) {
            return { ok: false, error: "value out of range" };
        }

        const nextRevision = this.nextRevision + 1;
        this.nextRevision = nextRevision;
        const state: ExampleState = { id, value, revision: nextRevision };
        this.states.set(id, state);
        this.Client.ExampleStateUpdate.FireAll(id, state);

        Logger.info(`ExampleService accepted request from ${player.Name}: ${id}=${value}`);
        return { ok: true };
    },
});

export const ExampleService = ExampleServiceObj;
export type ExampleServiceType = typeof ExampleServiceObj;
