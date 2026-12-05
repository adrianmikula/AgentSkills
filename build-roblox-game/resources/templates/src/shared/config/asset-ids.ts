export type AssetStatus = "draft" | "uploaded" | "moderating" | "verified" | "deprecated";

export interface AssetRegistryEntry {
    name: string;
    assetType: "model" | "image" | "audio" | "animation" | "video" | "mesh";
    assetId: string;
    source: string;
    status: AssetStatus;
}

export const ASSET_REGISTRY: AssetRegistryEntry[] = [
    // Add verified entries here. Keep placeholders explicit and status "draft".
];

export function getAssetId(name: string): string | undefined {
    return ASSET_REGISTRY.find((entry) => entry.name === name)?.assetId;
}
