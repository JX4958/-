import { image } from '@kit.ImageKit';

// 自带二维码编码器（字节模式 / EC 级别 L，版本 1–7）。
//
// 为什么要自己写：@kit.ScanKit 的 generateBarcode 依赖设备侧扫码服务，
// 于是绑定微生活时二维码永远画不出来，整条链路就死在第一步。
// 纯计算 + 自己拼 PixelMap，任何设备都能出图。
//
// 容量（L 级，字节）：v1 19 / v2 34 / v3 55 / v4 80 / v5 108 / v6 136 / v7 156。

const CAPACITY_L: number[] = [19, 34, 55, 80, 108, 136, 156];
const EC_PER_BLOCK_L: number[] = [7, 10, 15, 20, 26, 18, 20];
const BLOCKS_L: number[] = [1, 1, 1, 1, 1, 2, 2];
// 对齐图案中心坐标，下标 = 版本号 - 1（v1 无对齐图案，v7 = 6,22,38）
const ALIGN: number[][] = [
  [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38]
];

export class QrCode {
  static capacity(): number {
    return CAPACITY_L[CAPACITY_L.length - 1];
  }

  // 生成 bitmap：true = 黑模块
  static matrix(text: string): boolean[][] | null {
    const bytes: Uint8Array = QrCode.utf8(text);
    let ver: number = 0;
    // 头 12 bit（模式 4 + 长度 8）≈ 2 字节，要一起算进容量里
    for (let i: number = 0; i < CAPACITY_L.length; i++) {
      if (bytes.length + 2 <= CAPACITY_L[i]) {
        ver = i + 1;
        break;
      }
    }
    if (ver === 0) {
      return null;
    }
    const size: number = 17 + ver * 4;
    const m: boolean[][] = QrCode.blank(size);
    const fn: boolean[][] = QrCode.blank(size);   // 功能图案占位表
    QrCode.drawFunction(m, fn, ver, size);
    const data: Uint8Array = QrCode.encodeData(bytes, ver);
    QrCode.placeData(m, fn, data, size);
    let bestMask: number = 0;
    let bestScore: number = -1;
    let best: boolean[][] | null = null;
    for (let mask: number = 0; mask < 8; mask++) {
      const cand: boolean[][] = QrCode.clone(m);
      QrCode.applyMask(cand, fn, mask, size);
      QrCode.drawFormat(cand, mask, size);
      if (ver >= 7) {
        QrCode.drawVersion(cand, ver, size);
      }
      const score: number = QrCode.penalty(cand, size);
      if (bestScore < 0 || score < bestScore) {
        bestScore = score;
        bestMask = mask;
        best = cand;
      }
    }
    return best;
  }

  // 直接给 PixelMap（含 4 模块静区），失败返回 undefined
  static async pixelMap(text: string, scale: number): Promise<image.PixelMap | undefined> {
    const m: boolean[][] | null = QrCode.matrix(text);
    if (m === null) {
      return undefined;
    }
    const n: number = m.length;
    const quiet: number = 4;
    const px: number = (n + quiet * 2) * scale;
    const buf: ArrayBuffer = new ArrayBuffer(px * px * 4);
    const u8: Uint8Array = new Uint8Array(buf);
    // 全白不透明
    for (let i: number = 0; i < u8.length; i += 4) {
      u8[i] = 255;
      u8[i + 1] = 255;
      u8[i + 2] = 255;
      u8[i + 3] = 255;
    }
    for (let y: number = 0; y < n; y++) {
      for (let x: number = 0; x < n; x++) {
        if (!m[y][x]) {
          continue;
        }
        for (let dy: number = 0; dy < scale; dy++) {
          const row: number = (y + quiet) * scale + dy;
          for (let dx: number = 0; dx < scale; dx++) {
            const col: number = (x + quiet) * scale + dx;
            const at: number = (row * px + col) * 4;
            u8[at] = 16;
            u8[at + 1] = 40;
            u8[at + 2] = 24;
            u8[at + 3] = 255;
          }
        }
      }
    }
    try {
      const opts: image.InitializationOptions = {
        size: { width: px, height: px },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.OPAQUE
      };
      return await image.createPixelMap(buf, opts);
    } catch (e) {
      return undefined;
    }
  }

  // ── 基础工具 ──
  private static blank(n: number): boolean[][] {
    const g: boolean[][] = [];
    for (let y: number = 0; y < n; y++) {
      const row: boolean[] = [];
      for (let x: number = 0; x < n; x++) {
        row.push(false);
      }
      g.push(row);
    }
    return g;
  }

  private static clone(src: boolean[][]): boolean[][] {
    const g: boolean[][] = [];
    for (let y: number = 0; y < src.length; y++) {
      const row: boolean[] = [];
      for (let x: number = 0; x < src[y].length; x++) {
        row.push(src[y][x]);
      }
      g.push(row);
    }
    return g;
  }

  private static utf8(s: string): Uint8Array {
    const out: number[] = [];
    for (let i: number = 0; i < s.length; i++) {
      const c: number = s.charCodeAt(i);
      if (c < 0x80) {
        out.push(c);
      } else if (c < 0x800) {
        out.push(0xC0 | (c >> 6), 0x80 | (c & 0x3F));
      } else if (c < 0xD800 || c >= 0xE000) {
        out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
      } else {
        i++;
        const c2: number = s.charCodeAt(i);
        const cp: number = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
        out.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F),
          0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F));
      }
    }
    const u: Uint8Array = new Uint8Array(out.length);
    for (let i: number = 0; i < out.length; i++) {
      u[i] = out[i];
    }
    return u;
  }

  // ── 功能图案 ──
  private static drawFunction(m: boolean[][], fn: boolean[][], ver: number, size: number): void {
    const set: (x: number, y: number, dark: boolean) => void =
      (x: number, y: number, dark: boolean): void => {
        if (x < 0 || y < 0 || x >= size || y >= size) {
          return;
        }
        m[y][x] = dark;
        fn[y][x] = true;
      };
    // 三个定位图案 + 分隔符
    const finder = (ox: number, oy: number): void => {
      for (let y: number = -1; y <= 7; y++) {
        for (let x: number = -1; x <= 7; x++) {
          const inRing: boolean = (x >= 0 && x <= 6 && (y === 0 || y === 6)) ||
            (y >= 0 && y <= 6 && (x === 0 || x === 6));
          const inCore: boolean = x >= 2 && x <= 4 && y >= 2 && y <= 4;
          set(ox + x, oy + y, inRing || inCore);
        }
      }
    };
    finder(0, 0);
    finder(size - 7, 0);
    finder(0, size - 7);
    // 定位图案（timing）
    for (let i: number = 8; i < size - 8; i++) {
      set(i, 6, i % 2 === 0);
      set(6, i, i % 2 === 0);
    }
    // 对齐图案
    const centers: number[] = ALIGN[ver - 1];
    for (let a: number = 0; a < centers.length; a++) {
      for (let b: number = 0; b < centers.length; b++) {
        const cx: number = centers[a];
        const cy: number = centers[b];
        // 与定位图案重叠的位置不画
        if ((cx === 6 && cy === 6) || (cx === 6 && cy === size - 7) ||
          (cx === size - 7 && cy === 6)) {
          continue;
        }
        for (let dy: number = -2; dy <= 2; dy++) {
          for (let dx: number = -2; dx <= 2; dx++) {
            const ring: boolean = Math.abs(dx) === 2 || Math.abs(dy) === 2;
            const core: boolean = dx === 0 && dy === 0;
            set(cx + dx, cy + dy, ring || core);
          }
        }
      }
    }
    // 定时图案之外的固定黑点
    set(8, size - 8, true);
    // 预留格式信息区（先占位为亮，后面统一写）
    for (let i: number = 0; i <= 8; i++) {
      if (!fn[8][i] && i !== 6) { }
    }
    for (let i: number = 0; i < 9; i++) {
      if (i !== 6) {
        fn[8][i] = true;
      }
      fn[i][8] = true;
    }
    for (let i: number = 0; i < 8; i++) {
      fn[8][size - 1 - i] = true;
      fn[size - 1 - i][8] = true;
    }
    if (ver >= 7) {
      for (let i: number = 0; i < 6; i++) {
        for (let j: number = 0; j < 3; j++) {
          fn[size - 11 + j][i] = true;
          fn[i][size - 11 + j] = true;
        }
      }
    }
  }

  // ── 数据编码 ──
  private static encodeData(bytes: Uint8Array, ver: number): Uint8Array {
    const dataLen: number = CAPACITY_L[ver - 1];
    const out: Uint8Array = new Uint8Array(dataLen);
    let bitPos: number = 0;
    const put = (val: number, len: number): void => {
      for (let i: number = len - 1; i >= 0; i--) {
        const bit: number = (val >> i) & 1;
        const at: number = bitPos >> 3;
        if (bit !== 0) {
          out[at] = out[at] | (0x80 >> (bitPos & 7));
        }
        bitPos++;
      }
    };
    put(0x4, 4);                    // 字节模式
    put(bytes.length, 8);           // v1–v9 用 8 位字符计数
    for (let i: number = 0; i < bytes.length; i++) {
      put(bytes[i], 8);
    }
    const limit: number = dataLen * 8;
    if (bitPos + 4 <= limit) {
      put(0, 4);                    // 终止符
    }
    while (bitPos < limit) {
      put(0xEC, 8);
      if (bitPos >= limit) {
        break;
      }
      put(0x11, 8);
    }
    // 分块 + RS 交织
    const blocks: number = BLOCKS_L[ver - 1];
    const ecLen: number = EC_PER_BLOCK_L[ver - 1];
    const perBlock: number = dataLen / blocks;
    const inter: Uint8Array = new Uint8Array(dataLen + ecLen * blocks);
    const ecs: Uint8Array[] = [];
    for (let b: number = 0; b < blocks; b++) {
      const chunk: Uint8Array = new Uint8Array(perBlock);
      for (let i: number = 0; i < perBlock; i++) {
        chunk[i] = out[b * perBlock + i];
      }
      ecs.push(QrCode.rs(chunk, ecLen));
    }
    let at: number = 0;
    for (let i: number = 0; i < perBlock; i++) {
      for (let b: number = 0; b < blocks; b++) {
        inter[at++] = out[b * perBlock + i];
      }
    }
    for (let i: number = 0; i < ecLen; i++) {
      for (let b: number = 0; b < blocks; b++) {
        inter[at++] = ecs[b][i];
      }
    }
    return inter;
  }

  private static GF_EXP: Uint8Array | null = null;
  private static GF_LOG: Uint8Array | null = null;

  private static gfInit(): void {
    if (QrCode.GF_EXP !== null) {
      return;
    }
    const exp: Uint8Array = new Uint8Array(512);
    const log: Uint8Array = new Uint8Array(256);
    let x: number = 1;
    for (let i: number = 0; i < 255; i++) {
      exp[i] = x;
      log[x] = i;
      x = x << 1;
      if (x >= 0x100) {
        x = x ^ 0x11D;
      }
    }
    for (let i: number = 255; i < 512; i++) {
      exp[i] = exp[i - 255];
    }
    QrCode.GF_EXP = exp;
    QrCode.GF_LOG = log;
  }

  private static mul(a: number, b: number): number {
    if (a === 0 || b === 0) {
      return 0;
    }
    const exp: Uint8Array = QrCode.GF_EXP as Uint8Array;
    const log: Uint8Array = QrCode.GF_LOG as Uint8Array;
    return exp[log[a] + log[b]];
  }

  // Reeds-Solomon：给数据块补 ecLen 个校验码
  private static rs(data: Uint8Array, ecLen: number): Uint8Array {
    QrCode.gfInit();
    // 生成多项式 g(x) = Π (x - a^i)
    let gen: number[] = [1];
    for (let i: number = 0; i < ecLen; i++) {
      const next: number[] = [];
      for (let j: number = 0; j <= gen.length; j++) {
        next.push(0);
      }
      for (let j: number = 0; j < gen.length; j++) {
        next[j] = next[j] ^ gen[j];
        next[j + 1] = next[j + 1] ^ QrCode.mul(gen[j], QrCode.pow(i));
      }
      gen = next;
    }
    const rem: number[] = [];
    for (let i: number = 0; i < data.length; i++) {
      rem.push(data[i]);
    }
    for (let i: number = 0; i < data.length; i++) {
      const coef: number = rem[i];
      if (coef === 0) {
        continue;
      }
      for (let j: number = 0; j < gen.length; j++) {
        rem[i + j] = rem[i + j] ^ QrCode.mul(gen[j], coef);
      }
    }
    const ec: Uint8Array = new Uint8Array(ecLen);
    for (let i: number = 0; i < ecLen; i++) {
      ec[i] = rem[data.length + i];
    }
    return ec;
  }

  private static pow(i: number): number {
    const exp: Uint8Array = QrCode.GF_EXP as Uint8Array;
    return exp[i % 255];
  }

  // ── 数据落格（zigzag）──
  private static placeData(m: boolean[][], fn: boolean[][], data: Uint8Array, size: number): void {
    let idx: number = 0;
    let upward: boolean = true;
    for (let right: number = size - 1; right >= 1; right -= 2) {
      if (right === 6) {
        right--;
      }
      for (let vert: number = 0; vert < size; vert++) {
        const y: number = upward ? size - 1 - vert : vert;
        for (let c: number = 0; c < 2; c++) {
          const x: number = right - c;
          if (fn[y][x]) {
            continue;
          }
          let dark: boolean = false;
          if (idx < data.length * 8) {
            dark = ((data[idx >> 3] >> (7 - (idx & 7))) & 1) !== 0;
          }
          m[y][x] = dark;
          idx++;
        }
      }
      upward = !upward;
    }
  }

  private static applyMask(m: boolean[][], fn: boolean[][], mask: number, size: number): void {
    for (let y: number = 0; y < size; y++) {
      for (let x: number = 0; x < size; x++) {
        if (fn[y][x]) {
          continue;
        }
        let flip: boolean = false;
        if (mask === 0) { flip = (y + x) % 2 === 0; }
        else if (mask === 1) { flip = y % 2 === 0; }
        else if (mask === 2) { flip = x % 3 === 0; }
        else if (mask === 3) { flip = (y + x) % 3 === 0; }
        else if (mask === 4) { flip = (Math.floor(y / 2) + Math.floor(x / 3)) % 2 === 0; }
        else if (mask === 5) { flip = ((y * x) % 2 + (y * x) % 3) === 0; }
        else if (mask === 6) { flip = ((y * x) % 2 + (y * x) % 3) % 2 === 0; }
        else { flip = (((y + x) % 2 + (y * x) % 3) % 2) === 0; }
        if (flip) {
          m[y][x] = !m[y][x];
        }
      }
    }
  }

  // ── 格式 / 版本信息 ──
  private static drawFormat(m: boolean[][], mask: number, size: number): void {
    // L 级 = 01
    const data: number = (0x1 << 3) | mask;
    const bits: number = QrCode.bch(data, 0x537, 10) ^ 0x5412;    const at = (i: number): boolean => ((bits >> i) & 1) !== 0;
    // 注意行列：格式信息第一份绕着左上定位图案，第二份贴右侧与底部。
    for (let i: number = 0; i <= 5; i++) {
      m[i][8] = at(i);
    }
    m[7][8] = at(6);
    m[8][8] = at(7);
    m[8][7] = at(8);
    for (let i: number = 9; i <= 14; i++) {
      m[8][14 - i] = at(i);
    }
    for (let i: number = 0; i <= 7; i++) {
      m[8][size - 1 - i] = at(i);
    }
    for (let i: number = 8; i <= 14; i++) {
      m[size - 15 + i][8] = at(i);
    }
    m[size - 8][8] = true;
  }

  private static drawVersion(m: boolean[][], ver: number, size: number): void {
    const bits: number = QrCode.bch(ver, 0x1F25, 12);
    for (let i: number = 0; i < 18; i++) {
      const dark: boolean = ((bits >> i) & 1) !== 0;
      const a: number = size - 11 + (i % 3);
      const b: number = Math.floor(i / 3);
      m[b][a] = dark;
      m[a][b] = dark;
    }
  }

  // BCH：返回「数据位 + 校验位」的完整码字（deg 位校验，poly 为生成多项式）
  private static bch(data: number, poly: number, deg: number): number {
    let head: number = poly;
    let pd: number = 0;
    while (head > 1) {
      head = head >> 1;
      pd++;
    }
    let v: number = data << deg;
    for (let i: number = deg - 1; i >= 0; i--) {
      if (((v >> (i + pd)) & 1) !== 0) {
        v = v ^ (poly << i);
      }
    }
    return (data << deg) | (v & ((1 << deg) - 1));
  }

  private static penalty(m: boolean[][], size: number): number {
    let score: number = 0;
    // 行/列同色连续 ≥5
    for (let y: number = 0; y < size; y++) {
      let run: number = 1;
      for (let x: number = 1; x < size; x++) {
        if (m[y][x] === m[y][x - 1]) {
          run++;
          if (x === size - 1 && run >= 5) {
            score += 3 + (run - 5);
          }
        } else {
          if (run >= 5) {
            score += 3 + (run - 5);
          }
          run = 1;
        }
      }
    }
    for (let x: number = 0; x < size; x++) {
      let run: number = 1;
      for (let y: number = 1; y < size; y++) {
        if (m[y][x] === m[y - 1][x]) {
          run++;
          if (y === size - 1 && run >= 5) {
            score += 3 + (run - 5);
          }
        } else {
          if (run >= 5) {
            score += 3 + (run - 5);
          }
          run = 1;
        }
      }
    }
    // 2×2 同色块
    for (let y: number = 0; y < size - 1; y++) {
      for (let x: number = 0; x < size - 1; x++) {
        const c: boolean = m[y][x];
        if (m[y][x + 1] === c && m[y + 1][x] === c && m[y + 1][x + 1] === c) {
          score += 3;
        }
      }
    }
    return score;
  }
}
