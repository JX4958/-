import { CookieStore } from '../core/net/CookieStore';
import { JwHttpClient } from '../core/net/HttpClient';
import { SessionManager } from '../core/auth/SessionManager';
import { WebCookieBridge } from '../core/auth/WebCookieBridge';
import { FileUtil } from '../util/FileUtil';
import { JwDataStore } from './JwDataStore';
import { DiagLog } from './DiagLog';
import { WslApi } from '../core/wsl/WslApi';
import { ZhuliApi } from '../core/zhuli/ZhuliApi';
import { HomeLayout } from './HomeLayout';
import { TabLayout } from './TabLayout';
import { Prefs } from './Prefs';
import { LibraryStore } from '../core/libic/LibraryStore';
import { QzxyStore } from '../core/qzxy/QzxyStore';
import { ElectricStore } from '../core/wsl/ElectricStore';

// 全局单例，供 UI 与业务层共享。应用私有目录持久化 Cookie。
export class AppState {
  private static instance: AppState | null = null;

  readonly cookies: CookieStore = new CookieStore();
  readonly client: JwHttpClient;
  readonly session: SessionManager;
  readonly webBridge: WebCookieBridge;
  private appCtx: Context | null = null;
  private initialized: boolean = false;

  private constructor() {
    this.client = new JwHttpClient(this.cookies);
    this.session = new SessionManager(this.cookies, this.client);
    this.webBridge = new WebCookieBridge(this.cookies);
  }

  static get(): AppState {
    if (AppState.instance === null) {
      AppState.instance = new AppState();
    }
    return AppState.instance;
  }

  context(): Context {
    if (this.appCtx === null) {
      throw new Error('AppState 尚未初始化');
    }
    return this.appCtx;
  }

  async init(context: Context): Promise<void> {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.appCtx = context;
    // @StorageLink 绑定的键要先在 AppStorage 里存在，否则之后才创建的键
    // 不会触发首页 @Watch（绑定成功回首页仍显示「去绑定」）。setOrCreate 不覆盖已有值。
    AppStorage.setOrCreate<number>('wslTick', 0);
    AppStorage.setOrCreate<number>('libTick', 0);
    AppStorage.setOrCreate<number>('homeEditTick', 0);
    AppStorage.setOrCreate<number>('tabRoutesTick', 0);
    const dir: string = context.filesDir + '/session';
    FileUtil.ensureDir(dir);
    // 日志先挂上，后面每一步初始化都能留痕。
    DiagLog.attach(context.filesDir + '/logs');
    DiagLog.add('启动', '应用初始化，私有目录就绪');
    this.cookies.attachStorage(
      async (): Promise<string> => await FileUtil.readText(dir + '/cookies.json'),
      async (text: string): Promise<void> => await FileUtil.writeText(dir + '/cookies.json', text)
    );
    await this.cookies.load();
    DiagLog.add('启动', 'cookies 读取完成 ' + this.cookies.count().toString());
    // 正方 sid 也要跨进程存活，否则冷启动等于掉登录。
    this.session.attachSidStorage(
      async (): Promise<string> => await FileUtil.readText(dir + '/zf_sid.txt'),
      async (text: string): Promise<void> => await FileUtil.writeText(dir + '/zf_sid.txt', text)
    );
    await this.session.restoreSid();
    DiagLog.add('启动', 'sid 读取完成');
    await JwDataStore.get().loadCache(context);
    DiagLog.add('启动', '课表缓存读取完成');
    // 微生活身份（openid）同样跨进程存活，首页是否显示「已绑定」看这里。
    WslApi.attachAndLoad(context);
    DiagLog.add('启动', '微生活读取完成');
    // 住理生活（饮水）登录态同样落盘，登录过就保留
    ZhuliApi.attachAndLoad(context);
    // 补拉用户信息（姓名 / 一卡通余额），失败不影响启动。
    WslApi.refreshUserInfoIfNeeded(context);
    // 首页卡片顺序 / 显隐，以及图书馆上次抓到的实时空位。
    HomeLayout.attach(context);
    LibraryStore.attach(context);
    QzxyStore.attach(context);
    // 智能用电的余额 / 账单快照：进页面先出缓存，再后台刷新
    ElectricStore.attach(context);
    TabLayout.attach(context);
    // 设置项（如「显示非本周课程」）
    Prefs.attach(context);
    DiagLog.add('启动', '本地凭据恢复完成：sid=' + (this.session.getZfSid().length > 0 ? '有' : '无')
      + ' cookies=' + this.cookies.count()
      + ' 微生活=' + (WslApi.isBound() ? '已绑定' : '未绑定'));
  }
}
