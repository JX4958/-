import { socket, connection } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { DiagLog } from '../../common/DiagLog';

//
// 为什么要自建 HTTP 服务：saas-api 的 /api/wechat/auth 只能被微信内置浏览器打开
// 并带上 ?code=。
//
// frontUrl 用 **127.0.0.1**（不是局域网 IP）：微信和本应用在同一台手机上，
// 即使回调没被 App 收到（App 被后台冻结等），地址栏里那条带 code 的链接
//
// 服务器只做两件事：取 ?code=、回一张「绑定完成，请回到狮山通」的静态页。
// 不读取请求头以外的任何内容，也不写文件。

const PATH: string = '/wsl/callback';
const PORTS: number[] = [37679, 37680, 37681, 18420, 18421];

export class WslBindServer {
  private static srv: socket.TCPSocketServer | null = null;
  private static portNum: number = 0;
  private static sink: (code: string) => Promise<boolean> =
    (code: string): Promise<boolean> => Promise.resolve(false);
  private static fault: string = '';

  // 手机在局域网里的 IPv4，仅用于诊断日志（回调不再依赖它）。
  static lanIp(): string {
    try {
      const net: connection.NetHandle = connection.getDefaultNetSync();
      if (net === undefined || net === null || net.netId === 0) {
        return '';
      }
      const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(net);
      const links: connection.LinkAddress[] = props.linkAddresses;
      for (let i: number = 0; i < links.length; i++) {
        const addr: string = links[i].address.address;
        const fam: number = links[i].address.family ?? 1;
        if (fam === 1 && addr.length > 0 && addr !== '127.0.0.1' && addr.indexOf(':') < 0) {
          return addr;
        }
      }
    } catch (e) {
      DiagLog.add('微生活回调', '取局域网地址失败：' + ((e instanceof Error) ? e.message : ''));
    }
    return '';
  }

  static callbackUrl(): string {
    if (WslBindServer.portNum === 0) {
      return WslBindServer.fallbackUrl();
    }
    return 'http://127.0.0.1:' + WslBindServer.portNum + PATH;
  }

  // 端口全被占时的兜底地址：指向回环但没人监听，微信里会是一张白页，
  // 但地址栏里那条带 code 的链接仍然是完整的 —— 用户复制回来照样能绑。
  // 一退回就直接进服务大厅，code 就没了。
  static fallbackUrl(): string {
    return 'http://127.0.0.1:' + PORTS[0].toString() + PATH;
  }

  static lastError(): string {
    return WslBindServer.fault;
  }

  // 起服务并返回 frontUrl；端口全被占时返回空串（调用方走手动兜底）。
  static async start(onCode: (code: string) => Promise<boolean>): Promise<string> {
    WslBindServer.sink = onCode;
    WslBindServer.fault = '';
    await WslBindServer.stop();
    for (let i: number = 0; i < PORTS.length; i++) {
      const s: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
      try {
        await s.listen({ address: '0.0.0.0', port: PORTS[i], family: 1 });
        WslBindServer.srv = s;
        WslBindServer.portNum = PORTS[i];
        s.on('connect', (conn: socket.TCPSocketConnection): void => {
          WslBindServer.handle(conn);
        });
        DiagLog.add('微生活回调', '监听已就绪 ' + WslBindServer.callbackUrl() +
          '（局域网 ' + WslBindServer.lanIp() + '）');
        return WslBindServer.callbackUrl();
      } catch (e) {
        DiagLog.add('微生活回调', '端口 ' + PORTS[i] + ' 占用：' + ((e instanceof Error) ? e.message : ''));
      }
    }
    WslBindServer.fault = '本机端口都被占用，无法自动接收微信回调';
    return '';
  }

  static async stop(): Promise<void> {
    const s: socket.TCPSocketServer | null = WslBindServer.srv;
    WslBindServer.srv = null;
    WslBindServer.portNum = 0;
    if (s === null) {
      return;
    }
    try {
      s.off('connect');
      await s.close();
    } catch (e) {
      // 已关闭或从未成功监听，忽略。
    }
  }

  // 一条连接上可能收到多次 message（请求头分段到达），先到 code 就先赢。
  private static handle(conn: socket.TCPSocketConnection): void {
    let done: boolean = false;
    conn.on('message', (info: socket.SocketMessageInfo): void => {
      if (done) {
        return;
      }
      const text: string = WslBindServer.decode(info.message);
      const code: string = WslBindServer.parseCode(text);
      if (code.length === 0) {
        // 浏览器预取 /favicon.ico 之类的杂请求，回一张等待页即可。
        WslBindServer.reply(conn, 200, WslBindServer.page('请用微信扫码完成授权', false));
        return;
      }
      done = true;
      DiagLog.add('微生活回调', '收到微信授权码 len=' + code.length);
      // 先换成微生活身份，再决定回哪张页：验码失败要如实说「绑定未完成」，
      WslBindServer.sink(code).then((ok: boolean): void => {
        if (ok) {
          WslBindServer.reply(conn, 200, WslBindServer.page('授权已完成，请回到「狮山通」', true));
        } else {
          WslBindServer.reply(conn, 200, WslBindServer.page('绑定未完成', false,
            '授权码没有换成微生活身份。请回到「狮山通」重试，或用「复制链接」再授权一次。'));
        }
      }).catch((): void => {
        WslBindServer.reply(conn, 200, WslBindServer.page('绑定未完成', false,
          '授权码没有换成微生活身份。请回到「狮山通」重试。'));
      });
    });
    conn.on('close', (): void => {});
  }

  private static decode(buf: ArrayBuffer): string {
    try {
      const dec: util.TextDecoder = util.TextDecoder.create('utf-8');
      return dec.decodeToString(new Uint8Array(buf));
    } catch (e) {
      return '';
    }
  }

  // 只看请求行：GET /wsl/callback?code=xxx&state=yyy HTTP/1.1
  private static parseCode(text: string): string {
    const lineEnd: number = text.indexOf('\r\n');
    const line: string = lineEnd > 0 ? text.substring(0, lineEnd) : text;
    if (line.indexOf(PATH) < 0) {
      return '';
    }
    const idx: number = line.indexOf('code=');
    if (idx < 0) {
      return '';
    }
    let tail: string = line.substring(idx + 5);
    const amp: number = tail.indexOf('&');
    if (amp >= 0) {
      tail = tail.substring(0, amp);
    }
    const sp: number = tail.indexOf(' ');
    if (sp >= 0) {
      tail = tail.substring(0, sp);
    }
    return tail.length > 0 ? decodeURIComponent(tail) : '';
  }

  private static reply(conn: socket.TCPSocketConnection, status: number, html: string): void {
    const body: Uint8Array = new util.TextEncoder().encodeInto(html);
    const head: string = 'HTTP/1.1 ' + status + ' OK\r\n' +
      'Content-Type: text/html; charset=utf-8\r\n' +
      'Content-Length: ' + body.length.toString() + '\r\n' +
      'Cache-Control: no-store\r\n' +
      'Connection: close\r\n\r\n';
    conn.send({ data: head }).then((): void => {
      conn.send({ data: body.buffer as ArrayBuffer }).then((): void => {
        // 给客户端一点时间读完再断开，否则浏览器可能看到空响应。
        setTimeout((): void => {
          try {
            conn.close();
          } catch (e) {
            // 对端已断开。
          }
        }, 200);
      });
    }).catch((): void => {});
  }

  private static page(title: string, ok: boolean, detail: string = ''): string {
    const color: string = ok ? '#1B7A4B' : '#B03A2E';
    const tail: string = detail.length > 0 ? detail
      : (ok
        ? '微生活身份已保存，回到「狮山通」即可查看电费、淋浴、报修与座位。'
        : '这个地址只用于接收微信授权回调，请回到「狮山通」里继续。');
    return '<!DOCTYPE html><html><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width,initial-scale=1">' +
      '<title>' + title + '</title></head>' +
      '<body style="margin:0;font-family:-apple-system,sans-serif;background:#F4F7F3;' +
      'display:flex;align-items:center;justify-content:center;height:100vh">' +
      '<div style="padding:28px;text-align:center">' +
      '<div style="font-size:18px;color:' + color + ';font-weight:600">' + title + '</div>' +
      '<div style="margin-top:12px;font-size:13px;color:#6B7468;line-height:1.7;max-width:16em">' +
      tail + '</div></div></body></html>';
  }
}
