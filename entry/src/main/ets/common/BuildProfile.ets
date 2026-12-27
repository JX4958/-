// 构建期可配端点。留空表示关闭对应功能。
export class BuildProfile {
  static readonly UPDATE_MANIFEST_URL: string = '';
  static readonly DOWNLOAD_PAGE_URL: string = '';
  static readonly REPO_URL: string = 'https://github.com/zjy2968466837/SicnuJw';

  static updateEnabled(): boolean {
    return BuildProfile.UPDATE_MANIFEST_URL.length > 0;
  }
}
