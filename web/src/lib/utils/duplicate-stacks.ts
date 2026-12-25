import type { AssetResponseDto } from '@immich/sdk';

// Group only the assets returned for this gallery. An inaccessible or out-of-view
// photo can never become the cover or inflate its count.
export const groupDuplicateAssets = (assets: AssetResponseDto[]) => {
  const groups = new Map<string, AssetResponseDto[]>();
  for (const asset of assets) {
    if (asset.duplicateId && !asset.stack && asset.type === 'IMAGE') {
      const group = groups.get(asset.duplicateId) ?? [];
      group.push(asset);
      groups.set(asset.duplicateId, group);
    }
  }
  for (const group of groups.values()) {
    group.sort(
      (a, b) => (b.width ?? 0) * (b.height ?? 0) - (a.width ?? 0) * (a.height ?? 0) || a.id.localeCompare(b.id),
    );
  }
  return assets.flatMap((asset) => {
    const group = !asset.stack && asset.duplicateId ? groups.get(asset.duplicateId) : undefined;
    if (!group || group.length < 2) return [asset];
    if (group[0].id !== asset.id) return [];
    return [
      {
        ...asset,
        stack: {
          id: asset.duplicateId!,
          primaryAssetId: asset.id,
          assetCount: group.length,
          isDuplicate: true,
          duplicateAssetIds: group.map((a) => a.id),
        },
      },
    ];
  });
};
