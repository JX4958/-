// 严格类型的只读取值器，替代 org.json。不使用 any，逐层显式判定。
type JsonValue = string | number | boolean | null | JsonValue[] | JsonMap;
interface JsonMap {
  [key: string]: JsonValue | undefined;
}

export class JsonUtil {
  static parse(text: string): JsonValue | null {
    try {
      const v: unknown = JSON.parse(text) as unknown;
      return JsonUtil.normalize(v);
    } catch (e) {
      return null;
    }
  }

  private static normalize(v: unknown): JsonValue | null {
    if (v === null || typeof v === 'string' || typeof v === 'boolean' ||
        typeof v === 'number') {
      return v as JsonValue;
    }
    if (Array.isArray(v)) {
      const out: JsonValue[] = [];
      for (let i = 0; i < v.length; i++) {
        const item: JsonValue | null = JsonUtil.normalize(v[i] as unknown);
        out.push(item === null ? null : item);
      }
      return out;
    }
    if (typeof v === 'object') {
      const src: Record<string, unknown> = v as Record<string, unknown>;
      const out: JsonMap = {};
      const keys: string[] = Object.keys(src);
      for (let i = 0; i < keys.length; i++) {
        const k: string = keys[i];
        out[k] = JsonUtil.normalize(src[k]) ?? undefined;
      }
      return out;
    }
    return null;
  }

  static asMap(v: JsonValue | null): JsonMap | null {
    if (v === null || typeof v !== 'object' || Array.isArray(v)) {
      return null;
    }
    return v as JsonMap;
  }

  static asArray(v: JsonValue | null): JsonValue[] | null {
    if (v === null || !Array.isArray(v)) {
      return null;
    }
    return v;
  }

  static get(root: JsonValue | null, path: string): JsonValue | null {
    let cur: JsonValue | null = root;
    const parts: string[] = path.split('.');
    for (let i = 0; i < parts.length; i++) {
      const m: JsonMap | null = JsonUtil.asMap(cur);
      if (m === null) {
        return null;
      }
      const next: JsonValue | undefined = m[parts[i]];
      cur = next === undefined ? null : next;
      if (cur === null) {
        return null;
      }
    }
    return cur;
  }

  static str(root: JsonValue | null, path: string, fallback: string): string {
    const v: JsonValue | null = JsonUtil.get(root, path);
    if (v === null) {
      return fallback;
    }
    if (typeof v === 'string') {
      return v;
    }
    if (typeof v === 'number' || typeof v === 'boolean') {
      return String(v);
    }
    return fallback;
  }

  static num(root: JsonValue | null, path: string, fallback: number): number {
    const v: JsonValue | null = JsonUtil.get(root, path);
    if (v === null) {
      return fallback;
    }
    if (typeof v === 'number') {
      return v;
    }
    if (typeof v === 'string') {
      const n: number = Number(v);
      return isNaN(n) ? fallback : n;
    }
    return fallback;
  }
}
