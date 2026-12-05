import { KnitServer as Knit } from "@rbxts/knit";
import { Players } from "@rbxts/services";
import Logger from "shared/utils/logger";

// Import services here so Knit registers them before Start resolves.
// import "./services/example-service";

Knit.Start()
    .andThen(() => {
        Logger.info("Knit started on server");

        Players.PlayerAdded.Connect((player) => {
            Logger.debug(`Player joined: ${player.Name}`);
        });
    })
    .catch((err) => {
        Logger.error(`Knit failed to start on server: ${tostring(err)}`);
    });
