import type { UserRepository } from 'src/repositories/user.repository.js';
import type { PartnerRepository } from 'src/repositories/partner.repository.js';
import { getMyPartnerIds } from 'src/utils/asset.util.js';
import type { TimeBucketOptions } from 'src/repositories/asset.repository.js';
import { type Kysely, sql } from 'kysely';
import type { AuthDto } from 'src/dtos/auth.dto.js';
import type { TimeBucketDto } from 'src/dtos/time-bucket.dto.js';
import { AssetOrderBy, AssetStatus, AssetType, AssetVisibility } from 'src/enum.js';
import type { DB } from 'src/schema/index.js';
import { anyUuid, hasPeople, truncatedDate, withDefaultVisibility, withTagId } from 'src/utils/database.js';

export const isMainTimeline = (auth: AuthDto, dto: TimeBucketDto) =>
  !auth.sharedLink &&
  dto.userId === auth.user.id &&
  dto.visibility === AssetVisibility.Timeline &&
  !dto.albumId &&
  !dto.personId &&
  !dto.tagId &&
  !dto.bbox &&
  dto.isFavorite === undefined &&
  !dto.isTrashed;

// Album owners and invited members are both recorded in album_user.
// An uncorrelated membership query lets PostgreSQL build one hash set rather
// than costing a correlated album lookup for every asset (which also triggers expensive JIT).
export const inTimelineAlbum = (userId: string) => sql<boolean>`asset.id in (
  select aa."assetId" from album_user au
  join album a on a.id = au."albumId" and a."deletedAt" is null
  join album_asset aa on aa."albumId" = a.id
  where au."userId" = ${userId}::uuid
)`;

// Use createdAt's column statistics/index instead of an unindexed date_trunc
// expression, whose row estimate can make large upload months use nested loops.
export const inTimelineMonth = (timeBucket: string, orderBy?: AssetOrderBy) =>
  orderBy === AssetOrderBy.CreatedAt && /^\d{4,6}-\d{2}-01(?:T00:00:00(?:\.000)?Z)?$/.test(timeBucket)
    ? sql<boolean>`asset."createdAt" >= (${timeBucket}::timestamp at time zone 'UTC')
        and asset."createdAt" < ((${timeBucket}::timestamp + interval '1 month') at time zone 'UTC')`
    : sql<boolean>`${truncatedDate(orderBy)} = ${timeBucket}`;

export interface DuplicateTimelineScope {
  userIds?: string[];
  sharedUserId?: string;
  enabled?: boolean;
  duplicateId?: string;
  timeBucket?: string;
  orderBy?: AssetOrderBy;
  view?: TimeBucketOptions;
  // Only supplied after checking AssetRead for every ID.
  authorizedAssetIds?: string[];
}

// The access filter runs BEFORE grouping. Neither a cover nor a count can reveal
// another member's private photos. The duplicate finder remains the source of truth.
export const duplicateTimelineGroups = (db: Kysely<DB>, scope: DuplicateTimelineScope) =>
  db
    .selectFrom('asset')
    .select('asset.duplicateId')
    .select(
      sql<string[]>`array_agg(asset.id order by
      coalesce(asset.width::bigint * asset.height::bigint, 0) desc, asset.id)`.as('assetIds'),
    )
    .select(
      sql<string>`(array_agg(asset.id order by
      coalesce(asset.width::bigint * asset.height::bigint, 0) desc, asset.id))[1]`.as('primaryAssetId'),
    )
    .select(sql<number>`count(*)::int`.as('assetCount'))
    .where('asset.duplicateId', 'is not', null)
    .where('asset.stackId', 'is', null)
    .$if(!scope.authorizedAssetIds, (qb) =>
      qb
        .where('asset.deletedAt', scope.view?.isTrashed ? 'is not' : 'is', null)
        .$if(!!scope.view?.isTrashed, (qb) => qb.where('asset.status', '!=', AssetStatus.Deleted))
        .$if(!!scope.view?.visibility, (qb) => qb.where('asset.visibility', '=', scope.view!.visibility!))
        .$if(!scope.view?.visibility, withDefaultVisibility),
    )
    .where('asset.type', '=', AssetType.Image)
    .$if(!scope.authorizedAssetIds, (qb) =>
      qb.where((eb) =>
        eb.or([
          eb('asset.ownerId', '=', anyUuid(scope.userIds ?? [])),
          scope.sharedUserId ? inTimelineAlbum(scope.sharedUserId) : sql<boolean>`false`,
          // Album access has already been validated by TimelineService.
          scope.view?.albumId ? sql<boolean>`true` : sql<boolean>`false`,
        ]),
      ),
    )
    .$if(!!scope.authorizedAssetIds, (qb) => qb.where('asset.id', '=', anyUuid(scope.authorizedAssetIds!)))
    .$if(!!scope.view?.albumId, (qb) =>
      qb.where(
        'asset.id',
        'in',
        db.selectFrom('album_asset').select('assetId').where('albumId', '=', scope.view!.albumId!),
      ),
    )
    .$if(!!scope.view?.personId, (qb) => hasPeople(qb, [scope.view!.personId!]))
    .$if(!!scope.view?.tagId, (qb) => withTagId(qb, scope.view!.tagId!))
    .$if(scope.view?.isFavorite !== undefined, (qb) => qb.where('asset.isFavorite', '=', scope.view!.isFavorite!))
    .$if(!!scope.view?.assetType, (qb) => qb.where('asset.type', '=', scope.view!.assetType!))
    .$if(scope.view?.isDuplicate !== undefined, (qb) =>
      qb.where('asset.duplicateId', scope.view!.isDuplicate ? 'is not' : 'is', null),
    )
    .$if(!!scope.view?.bbox, (qb) => {
      const { west, south, east, north } = scope.view!.bbox!;
      return qb.where(
        'asset.id',
        'in',
        db
          .selectFrom('asset_exif')
          .select('assetId')
          .where('latitude', '>=', south)
          .where('latitude', '<=', north)
          .where((eb) =>
            west <= east
              ? eb.and([eb('longitude', '>=', west), eb('longitude', '<=', east)])
              : eb.or([eb('longitude', '>=', west), eb('longitude', '<=', east)]),
          ),
      );
    })
    .$if(scope.enabled === false, (qb) => qb.where(sql<boolean>`false`))
    .$if(!!scope.duplicateId, (qb) => qb.where('asset.duplicateId', '=', scope.duplicateId!))
    // Only examine groups that have a member in the requested month. Group
    // members themselves remain unrestricted by date, preserving cross-month covers.
    .$if(!!scope.timeBucket, (qb) =>
      qb.where(
        'asset.duplicateId',
        'in',
        db
          .selectFrom('asset')
          .select('duplicateId')
          .where('duplicateId', 'is not', null)
          .where(inTimelineMonth(scope.timeBucket!, scope.orderBy)),
      ),
    )
    .groupBy('asset.duplicateId')
    .having(sql<number>`count(*)`, '>', 1);

export const getDuplicateTimelineScope = async (
  auth: AuthDto,
  userRepository: UserRepository,
  partnerRepository: PartnerRepository,
): Promise<DuplicateTimelineScope> => {
  if (auth.sharedLink) return { enabled: false };
  const partnerIds = await getMyPartnerIds({ userId: auth.user.id, repository: partnerRepository });
  return {
    userIds: [auth.user.id, ...partnerIds],
    sharedUserId: auth.user.id,
    view: { visibility: AssetVisibility.Timeline },
  };
};
