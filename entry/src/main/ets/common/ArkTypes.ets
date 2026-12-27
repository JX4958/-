// 跨文件类型契约：禁止 any / unknown / 解构赋值 / 动态属性访问。
// ArkTS 不支持索引签名（arkts-no-indexed-signatures），统一用 Map 传递键值集合。
export type JObj = Map<string, string>;

export interface Result<T> {
  ok: boolean;
  value: T | null;
  error: AppError | null;
}

export class AppError extends Error {
  readonly code: number;
  readonly kind: string;

  constructor(kind: string, code: number, message: string) {
    super(message);
    this.name = 'AppError';
    this.kind = kind;
    this.code = code;
  }
}

export class AuthExpiredException extends AppError {
  constructor(message: string) {
    super('AUTH_EXPIRED', 401, message);
    this.name = 'AuthExpiredException';
  }
}

export class NetworkException extends AppError {
  constructor(kind: string, code: number, message: string) {
    super(kind, code, message);
    this.name = 'NetworkException';
  }
}

export class ParseException extends AppError {
  constructor(message: string) {
    super('PARSE', 500, message);
    this.name = 'ParseException';
  }
}

export function ok<T>(value: T): Result<T> {
  const r: Result<T> = { ok: true, value: value, error: null };
  return r;
}

export function fail<T>(error: AppError): Result<T> {
  const r: Result<T> = { ok: false, value: null, error: error };
  return r;
}

// 简易互斥锁，替代 Kotlin Mutex。每个 CAS 子系统各持有一把。
export class AsyncLock {
  private queue: Array<() => void> = [];
  private locked: boolean = false;

  async run<T>(body: () => Promise<T>): Promise<T> {
    if (this.locked) {
      await new Promise<void>((resolve: () => void): void => {
        this.queue.push(resolve);
      });
    }
    this.locked = true;
    try {
      return await body();
    } finally {
      this.locked = false;
      const next: (() => void) | undefined = this.queue.shift();
      if (next !== undefined) {
        next();
      }
    }
  }
}

export function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}
