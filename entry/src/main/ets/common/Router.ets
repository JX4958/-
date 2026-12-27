// 轻量页面栈：用 AppStorage 承载「当前子页路由」，Index 据此在 MainTabs 之上叠加子页。
// 必须是真的栈：zhxg → zhxg_holiday 这类二级跳转，返回要回到 zhxg，而不是一路弹回 tab。
export class Router {  static readonly KEY: string = 'navRoute';
  private static stack: string[] = [];

  static init(): void {
    Router.stack = [];
    AppStorage.setOrCreate<string>(Router.KEY, '');
  }

  static push(route: string): void {
    if (route.length === 0) {
      return;
    }
    Router.stack.push(route);
    // 包在 animateTo 里，子页容器的 transition 才会真的播（否则是「啪」一下全屏出现，
    // 观感上就像浏览器跳到新页面）
    animateTo({ duration: 260, curve: Curve.Friction }, (): void => {
      AppStorage.setOrCreate<string>(Router.KEY, route);
    });
  }

  // 弹出一层；仍停留在子页时返回 true（调用方据此决定是否拦截系统返回）。
  static back(): boolean {
    Router.stack.pop();
    const top: string = Router.stack.length === 0 ? '' : Router.stack[Router.stack.length - 1];
    animateTo({ duration: 240, curve: Curve.Friction }, (): void => {
      AppStorage.setOrCreate<string>(Router.KEY, top);
    });
    return top.length > 0;
  }

  static current(): string {
    const v: string | undefined = AppStorage.get<string>(Router.KEY);
    return v === undefined ? '' : v;
  }

  static depth(): number {
    return Router.stack.length;
  }
}
