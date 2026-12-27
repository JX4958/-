import { AppConst } from '../../common/AppConst';

// 手工 CookieJar：请求前拼 header，响应后回灌并持久化。
export interface CookieRecord {
  name: string;
  value: string;
  domain: string;
  path: string;
  expires: number;
}

interface CookieFile {
  records: CookieRecord[];
}

export class CookieStore {
  private records: CookieRecord[] = [];
  private persistFn: ((text: string) => Promise<void>) | null = null;
  private loadFn: (() => Promise<string>) | null = null;

  attachStorage(loadFn: () => Promise<string>, persistFn: (text: string) => Promise<void>): void {
    this.loadFn = loadFn;
    this.persistFn = persistFn;
  }

  async load(): Promise<void> {
    if (this.loadFn === null) {
      return;
    }
    try {
      const raw: string = await this.loadFn();
      if (raw.length === 0) {
        return;
      }
      const parsed: CookieFile = JSON.parse(raw) as CookieFile;
      if (parsed.records !== undefined && Array.isArray(parsed.records)) {
        this.records = parsed.records;
      }
    } catch (e) {
      this.records = [];
    }
  }

  // 从 set-cookie 数组回灌。CASTGC 常挂 Path=/authserver，必须保留 path 才能按路径命中。
  absorb(setCookies: string[], url: string): void {
    const domain: string = CookieStore.hostOf(url);
    for (let i: number = 0; i < setCookies.length; i++) {
      const line: string = setCookies[i];
      const semi: number = line.indexOf(';');
      const pair: string = (semi < 0 ? line : line.substring(0, semi)).trim();
      const eq: number = pair.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      const name: string = pair.substring(0, eq).trim();
      const value: string = pair.substring(eq + 1).trim();
      let path: string = '/';
      const lower: string = line.toLowerCase();
      const pIdx: number = lower.indexOf('path=');
      if (pIdx >= 0) {
        const tail: string = line.substring(pIdx + 5);
        const end: number = tail.indexOf(';');
        path = (end < 0 ? tail : tail.substring(0, end)).trim();
      }
      if (path.length === 0) {
        path = '/';
      }
      const maxAgeIdx: number = lower.indexOf('max-age=');
      let expires: number = 0;
      if (maxAgeIdx >= 0) {
        const tail: string = line.substring(maxAgeIdx + 8);
        const end: number = tail.indexOf(';');
        const secs: number = Number((end < 0 ? tail : tail.substring(0, end)).trim());
        if (!isNaN(secs)) {
          expires = secs <= 0 ? -1 : Date.now() + secs * 1000;
        }
      }
      this.put({ name: name, value: value, domain: domain, path: path, expires: expires });
    }
  }

  private put(rec: CookieRecord): void {
    for (let i: number = 0; i < this.records.length; i++) {
      const c: CookieRecord = this.records[i];
      if (c.name === rec.name && c.domain === rec.domain && c.path === rec.path) {
        if (rec.expires === -1 || rec.value.length === 0) {
          this.records.splice(i, 1);
        } else {
          this.records[i] = rec;
        }
        return;
      }
    }
    if (rec.expires !== -1 && rec.value.length > 0) {
      this.records.push(rec);
    }
  }

  loadForRequest(url: string): string {
    const now: number = Date.now();
    const host: string = CookieStore.hostOf(url);
    const path: string = CookieStore.pathOf(url);
    // jwcxk 上同时存在 SESSION（Path=/student/，未登录时种下的）和
    // SESSION（Path=/，真正登录后服务的会话）：服务端只认第一条当会话。
    //   两条都发（/student/ 在前） → 200 / 6923 B / title=登入页面
    //   只发 /student/            → 200 / 6923 B / title=登入页面
    //   只发 /                    → 200 / 40025 B / title=课表   ← 正确
    // 因此同名 Cookie 只发「路径最短」的那一条（更靠根 = 更可能是真会话）。
    const hits: CookieRecord[] = [];
    for (let i: number = 0; i < this.records.length; i++) {
      const c: CookieRecord = this.records[i];
      if (c.expires !== 0 && c.expires < now) {
        continue;
      }
      if (!CookieStore.domainMatches(host, c.domain)) {
        continue;
      }
      if (!path.startsWith(c.path)) {
        continue;
      }
      let dup: number = -1;
      for (let j: number = 0; j < hits.length; j++) {
        if (hits[j].name === c.name) {
          dup = j;
          break;
        }
      }
      if (dup < 0) {
        hits.push(c);
      } else if (c.path.length < hits[dup].path.length) {
        hits[dup] = c;
      }
    }
    const parts: string[] = [];
    for (let i: number = 0; i < hits.length; i++) {
      parts.push(hits[i].name + '=' + hits[i].value);
    }
    return parts.join('; ');
  }

  has(name: string): boolean {
    for (let i: number = 0; i < this.records.length; i++) {
      if (this.records[i].name === name) {
        return true;
      }
    }
    return false;
  }

  // 有的站点把会话 token 直接写进 Cookie（名就叫 token），取出来给 header 用。
  valueOf(name: string): string {
    const now: number = Date.now();
    for (let i: number = 0; i < this.records.length; i++) {
      const c: CookieRecord = this.records[i];
      if (c.name === name && (c.expires === 0 || c.expires > now)) {
        return c.value;
      }
    }
    return '';
  }

  clear(): void {
    this.records = [];
  }

  count(): number {
    return this.records.length;
  }

  async persist(): Promise<void> {
    if (this.persistFn === null) {
      return;
    }
    const data: CookieFile = { records: this.records };
    await this.persistFn(JSON.stringify(data));
  }

  private static hostOf(url: string): string {
    const s: string = url.replace(/^[a-zA-Z]+:\/\//, '');
    const slash: number = s.indexOf('/');
    const hostPort: string = slash < 0 ? s : s.substring(0, slash);
    const colon: number = hostPort.indexOf(':');
    return colon < 0 ? hostPort : hostPort.substring(0, colon);
  }

  private static pathOf(url: string): string {
    const s: string = url.replace(/^[a-zA-Z]+:\/\//, '');
    const slash: number = s.indexOf('/');
    if (slash < 0) {
      return '/';
    }
    const q: number = s.indexOf('?', slash);
    return q < 0 ? s.substring(slash) : s.substring(slash, q);
  }

  private static domainMatches(host: string, domain: string): boolean {
    if (domain.length === 0 || host === domain) {
      return true;
    }
    const bare: string = domain.startsWith('.') ? domain.substring(1) : domain;
    return host === bare || host.endsWith('.' + bare);
  }

  // 三系统探测用：只判断指定域下是否有会话 Cookie。
  hasSessionFor(origin: string): boolean {
    const host: string = CookieStore.hostOf(origin);
    for (let i: number = 0; i < this.records.length; i++) {
      if (CookieStore.domainMatches(host, this.records[i].domain)) {
        return true;
      }
    }
    return false;
  }
}
