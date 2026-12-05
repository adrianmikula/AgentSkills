import { KnitClient as Knit } from "@rbxts/knit";
import { ReplicatedStorage } from "@rbxts/services";
import Logger from "shared/utils/logger";

// Import controllers here so Knit registers them before Start resolves.
// import "./controllers/example-controller";

// If Knit creates its Services folder during server start, wait for the
// replicated marker before calling Knit.Start() on the client.
// Adjust the path to match the project's Rojo/package layout.
const knitModule = ReplicatedStorage
    .WaitForChild("include")
    .WaitForChild("node_modules")
    .WaitForChild("@rbxts")
    .WaitForChild("knit")
    .WaitForChild("Knit") as Folder;
knitModule.WaitForChild("Services");

Knit.Start()
    .andThen(() => {
        Logger.info("Knit started on client");

        // Connect RemoteSignals here, after Knit.Start() has resolved.
        // const getController = Knit.GetController as unknown as (name: string) => unknown;
        // const controller = getController("ExampleController") as { ConnectRemoteSignals(): void };
        // controller.ConnectRemoteSignals();
    })
    .catch((err) => {
        Logger.error(`Knit failed to start on client: ${tostring(err)}`);
    });
