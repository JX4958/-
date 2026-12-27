import { FileUtil } from '../../util/FileUtil';
import { ZhuliSaved, ZhuliDevice } from './ZhuliApi';

export class ZhuliDevStore {
  private static path(ctx: Context, userId: string): string {
    return ctx.filesDir + '/zhuli_dev_' + userId + '.json';
  }

  private static read(ctx: Context, userId: string): ZhuliSaved[] {
    const text: string = FileUtil.syncPeek(ZhuliDevStore.path(ctx, userId));
    if (text.length === 0) {
      return [];
    }
    try {
      const arr: Object[] = JSON.parse(text) as Object[];
      const out: ZhuliSaved[] = [];
      for (let i: number = 0; i < arr.length; i++) {
        const m: Record<string, Object> = arr[i] as Record<string, Object>;
        const id: Object | undefined = m['id'];
        if (id === undefined || id === null) {
          continue;
        }
        const s: ZhuliSaved = {
          id: id.toString(),
          name: m['name'] === undefined ? '' : (m['name'] as Object).toString(),
          location: m['location'] === undefined ? '' : (m['location'] as Object).toString()
        };
        out.push(s);
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  private static async write(ctx: Context, userId: string, list: ZhuliSaved[]): Promise<void> {
    await FileUtil.writeText(ZhuliDevStore.path(ctx, userId), JSON.stringify(list));
  }

  static load(ctx: Context, userId: string): ZhuliSaved[] {
    return ZhuliDevStore.read(ctx, userId);
  }

  // 加入/更新一台设备（存在就更新名字与位置，并置顶）
  static async save(ctx: Context, userId: string, dev: ZhuliDevice): Promise<void> {
    const cur: ZhuliSaved[] = ZhuliDevStore.read(ctx, userId);
    const out: ZhuliSaved[] = [];
    const one: ZhuliSaved = {
      id: dev.id,
      name: dev.name.length > 0 ? dev.name : dev.id,
      location: dev.location
    };
    out.push(one);
    for (let i: number = 0; i < cur.length; i++) {
      if (cur[i].id !== dev.id) {
        out.push(cur[i]);
      }
    }
    await ZhuliDevStore.write(ctx, userId, out);
  }

  static async remove(ctx: Context, userId: string, id: string): Promise<void> {
    const cur: ZhuliSaved[] = ZhuliDevStore.read(ctx, userId);
    const out: ZhuliSaved[] = cur.filter((d: ZhuliSaved): boolean => d.id !== id);
    await ZhuliDevStore.write(ctx, userId, out);
  }

  static async clear(ctx: Context, userId: string): Promise<void> {
    await FileUtil.remove(ZhuliDevStore.path(ctx, userId));
  }
}
