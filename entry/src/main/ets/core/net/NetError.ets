import { AppError, NetworkException } from '../../common/ArkTypes';

export enum NetErrorKind {
  NO_NETWORK = 'NO_NETWORK',
  NO_CAMPUS = 'NO_CAMPUS',
  TIMEOUT = 'TIMEOUT',
  SERVER = 'SERVER',
  AUTH_EXPIRED = 'AUTH_EXPIRED',
  PARSE = 'PARSE',
  UNKNOWN = 'UNKNOWN'
}

export class NetError {
  static fromCode(code: number, detail: string): NetworkException {
    if (code === 2300006 || code === 2300007) {
      return new NetworkException(NetErrorKind.NO_NETWORK, code, '无网络连接，请检查 Wi-Fi 或移动数据');
    }
    if (code === 2300023 || code === 2300028 || code === 2300008) {
      return new NetworkException(NetErrorKind.NO_CAMPUS, code, '无法访问校园网，请确认已连接校园网或 VPN');
    }
    if (code === 2300060 || code === 2300058) {
      return new NetworkException(NetErrorKind.TIMEOUT, code, '请求超时，请稍后重试');
    }
    return new NetworkException(NetErrorKind.UNKNOWN, code, detail.length > 0 ? detail : '网络请求失败');
  }

  static server(detail: string): NetworkException {
    return new NetworkException(NetErrorKind.SERVER, 500, detail);
  }

  static message(e: AppError | null): string {
    if (e === null) {
      return '';
    }
    return e.message.length > 0 ? e.message : e.kind;
  }
}
