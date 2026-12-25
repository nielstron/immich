import { Injectable } from '@nestjs/common';
import { AssetResponseDto, mapAsset } from 'src/dtos/asset-response.dto.js';
import { AuthDto } from 'src/dtos/auth.dto.js';
import { BaseService } from 'src/services/base.service.js';

@Injectable()
export class ViewService extends BaseService {
  getUniqueOriginalPaths(auth: AuthDto): Promise<string[]> {
    return this.viewRepository.getUniqueOriginalPaths(auth.user.id);
  }

  async getAssetsByOriginalPath(auth: AuthDto, path: string): Promise<AssetResponseDto[]> {
    const assets = await this.viewRepository.getAssetsByOriginalPath(auth.user.id, path);
    const groups = new Map<string, typeof assets>();
    for (const asset of assets) {
      if (asset.duplicateId && !asset.stackId && asset.type === 'IMAGE') {
        const group = groups.get(asset.duplicateId) ?? [];
        group.push(asset);
        groups.set(asset.duplicateId, group);
      }
    }
    for (const group of groups.values())
      group.sort(
        (a, b) => (b.width ?? 0) * (b.height ?? 0) - (a.width ?? 0) * (a.height ?? 0) || a.id.localeCompare(b.id),
      );
    return assets.flatMap((asset) => {
      const group = !asset.stackId && asset.duplicateId ? groups.get(asset.duplicateId) : undefined;
      if (group && group.length > 1 && group[0].id !== asset.id) return [];
      const data = mapAsset(asset, { auth });
      if (group && group.length > 1)
        data.stack = {
          id: asset.duplicateId!,
          primaryAssetId: asset.id,
          assetCount: group.length,
          isDuplicate: true,
          duplicateAssetIds: group.map((a) => a.id),
        };
      return [data];
    });
  }
}
