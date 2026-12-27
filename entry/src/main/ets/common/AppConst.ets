// 全局常量与网络端点。
export class AppConst {
  static readonly BUNDLE_NAME: string = 'cn.edu.sicnu.scnujw.hm';
  static readonly VERSION_NAME: string = '2.0';
  static readonly VERSION_CODE: number = 23;

  static readonly CAS_ORIGIN: string = 'https://authserver.sicnu.edu.cn';
  static readonly ZF_ORIGIN: string = 'http://202.115.194.60';
  static readonly JWCXK_ORIGIN: string = 'https://jwcxk.sicnu.edu.cn';
  static readonly ZHXG_ORIGIN: string = 'https://zhxg.sicnu.edu.cn';

  // 学工域禁止抓取页面原文
  static readonly BLOCKED_HOST: string = 'zhxg.sicnu.edu.cn';

  static readonly SERVICE_ZF: string = 'http://202.115.194.60/CasLogin.aspx';
  static readonly SERVICE_JWCXK: string = 'https://jwcxk.sicnu.edu.cn/student/sso/login';
  static readonly SERVICE_ZHXG: string = 'https://zhxg.sicnu.edu.cn/callback/edu/';

  // 正方教务页面路径
  static readonly ZF_INDEX: string = 'Index/wp_StudentIndex.aspx';
  static readonly ZF_PROGRESS: string = 'ScoreQuery/wp_MyLearnProgress_Query.aspx';
  static readonly ZF_BYXW: string = 'ScoreQuery/wp_MyByXwProgress_Query.aspx';
  static readonly ZF_USUAL: string = 'ScoreQuery/wp_MyUsualScore_Query.aspx';
  static readonly ZF_ELECT_SCORE: string = 'ScoreQuery/wp_MyElectCourseScore_Query.aspx';
  static readonly ZF_OTHER_SCORE: string = 'ScoreQuery/wp_MyOtherScore_Query.aspx';
  static readonly ZF_EXAM: string = 'ExamManage/wp_StudentExamArrangeResult_PrintBySelf.aspx';
  static readonly ZF_TEACHING_PLAN: string = 'TeachingPlan/wp_MyTeachingPlan_Details.aspx';
  static readonly ZF_ELECT: string = 'CurriculumSelectByStudent/wp_ElectCourseResult_List.aspx';
  static readonly ZF_PLAN_DETAIL: string = 'Common/wpExecutePlanDetails.aspx';

  static readonly ALIVE_WINDOW_MS: number = 120000;
  static readonly TICKET_MIN_INTERVAL_MS: number = 3000;
  // 某个子系统被判「需重新登录」后，这么多毫秒内不再重复换票/探测（直接让页面显示登录引导）
  static readonly REAUTH_COOLDOWN_MS: number = 60000;
  static readonly ESTABLISH_MAX_HOPS: number = 12;
  static readonly ESTABLISH_TIMEOUT_MS: number = 45000;

  static readonly UA_DESKTOP: string =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static readonly UA_MOBILE: string =
    'Mozilla/5.0 (Linux; Android 12; HarmonyOS) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static readonly CACHE_SCHEDULE_DAYS: number = 7;
  static readonly DIAG_MAX_BYTES: number = 8 * 1024 * 1024;
  static readonly RESIGN_NOTICE_DAYS: number = 30;
}

export class ZhgxDomainGuard {
  // 唯一判定点：命中即丢弃，不得写入日志、不得注入 JS、不得进入上报体。
  static isBlocked(urlOrText: string): boolean {
    return urlOrText.indexOf(AppConst.BLOCKED_HOST) >= 0;
  }
}
