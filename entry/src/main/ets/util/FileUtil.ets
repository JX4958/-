import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppError } from '../common/ArkTypes';

// 应用私有目录读写。缓存、Cookie、诊断日志都只落在本目录。
export class FileUtil {
  static ensureDir(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        fs.mkdirSync(path, true);
      }
    } catch (e) {
      // 目录已存在或不可写时由上层降级。
    }
  }

  // 先写 .tmp 再 rename：直接 TRUNC 覆盖时，进程在写一半被杀就会留下 0 字节文件，
  // 下次启动读到空文件（课表、Cookie 都踩过），轻则缓存丢，重则启动卡死。
  static async writeText(path: string, text: string): Promise<void> {
    try {
      const tmp: string = path + '.tmp';
      const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE);
      fs.writeSync(f.fd, text);
      fs.closeSync(f);
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
      fs.renameSync(tmp, path);
    } catch (e) {
      throw new AppError('IO', 500, '写入本地数据失败');
    }
  }

  static async readText(path: string): Promise<string> {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      const stat = fs.statSync(path);
      // 同 syncPeek：0 字节文件交给 readSync 会挂住线程，先挡掉。
      if (stat.size === 0) {
        return '';
      }
      const buf: ArrayBuffer = new ArrayBuffer(stat.size);
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const decoder: util.TextDecoder = new util.TextDecoder('utf-8');
      return decoder.decode(new Uint8Array(buf));
    } catch (e) {
      return '';
    }
  }

  // 同步只读，用于启动时快速读取缓存（失败返回空串，不抛异常）。
  static syncPeek(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      const stat = fs.statSync(path);
      // 0 字节文件必须直接返回：ArrayBuffer(0) 交给 fs.readSync 会卡住整个 JS 线程，
      // 表现就是「启动页一直停在『正在准备本地数据…』」。缓存文件被写坏成 0 字节
      if (stat.size === 0) {
        return '';
      }
      const buf: ArrayBuffer = new ArrayBuffer(stat.size);
      const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const decoder: util.TextDecoder = new util.TextDecoder('utf-8');
      return decoder.decode(new Uint8Array(buf));
    } catch (e) {
      return '';
    }
  }

  // 追加写。诊断日志高频调用，失败一律吞掉，绝不因为写日志把业务流程带崩。
  static appendText(path: string, text: string): void {
    try {
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, text);
      fs.closeSync(f);
    } catch (e) {
      // 忽略：日志不是业务前置条件。
    }
  }

  static async remove(path: string): Promise<void> {    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (e) {
      // 忽略。
    }
  }
}
