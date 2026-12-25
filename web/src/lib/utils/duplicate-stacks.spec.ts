import { describe, expect, it } from 'vitest';
import type { AssetResponseDto } from '@immich/sdk';
import { groupDuplicateAssets } from './duplicate-stacks';
const asset = (id: string, ownerId: string, width = 100, extra = {}) => ({ id, ownerId, duplicateId: 'group', type: 'IMAGE', width, height: 100, ...extra }) as AssetResponseDto;
describe('duplicate galleries', () => {
  it('groups different owners and selects the highest resolution in this view', () => {
    const a=asset('a','owner-a'), b=asset('b','owner-b',200);
    const result=groupDuplicateAssets([a,b]);
    expect(result).toHaveLength(1);
    expect(result[0].id).toBe('b');
    expect(result[0].stack?.duplicateAssetIds).toEqual(['b','a']);
    expect(a.stack).toBeUndefined();
    expect(b.stack).toBeUndefined();
  });
  it('retains a sole matching image even if another view has a higher resolution cover', () => {
    const a=asset('a','owner-a');
    expect(groupDuplicateAssets([a])).toEqual([a]);
  });
  it('keeps manual stacks and already grouped folder results intact', () => {
    const manual=asset('a','owner-a',100,{stack:{id:'manual'}});
    const grouped=asset('b','owner-a',100,{stack:{id:'group',isDuplicate:true,assetCount:2}});
    expect(groupDuplicateAssets([manual,grouped])).toEqual([manual,grouped]);
  });
  it('uses a stable cover when resolutions tie', () => {
    expect(groupDuplicateAssets([asset('b','one'),asset('a','two')])[0].id).toBe('a');
  });
});
