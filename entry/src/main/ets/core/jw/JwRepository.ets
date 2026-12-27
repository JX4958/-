import { AppState } from '../../common/AppState';
import { AppConst } from '../../common/AppConst';
import { AuthSystem } from '../../core/auth/AuthSystem';
import { ScheduleResult } from '../jwcxk/ScheduleParser';
import { JwcxkApi } from '../jwcxk/JwcxkApi';
import { ScoreParser, ScoreResult } from './ScoreParser';
import { ExamParser, ExamItem } from './ExamParser';
import { ProgressParser, LearnProgress, UsualScoreParser, UsualPage,
  ElectResultParser, ElectPage, ElectRow } from './ZfParsers';
import { ZfForm, SelectOption } from './ZfForm';
import { StudentInfoParser, StudentInfo } from './StudentInfoParser';
import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { JwDataStore } from '../../common/JwDataStore';
import { DiagLog } from '../../common/DiagLog';
import { HttpResponse, slowOpt, bulkOpt, RequestOpt } from '../net/HttpClient';
import { DateUtil } from '../../common/DateUtil';
import { Context } from '@kit.AbilityKit';

// 只认正方自己的错误特征，不用宽泛的「统一身份认证」等字样，
// 否则页面里一个登录链接就会把正常数据判死。
// 区分两类：登录态失效要引导重新登录；Runtime Error 这类页面自身异常，
// 对大一新生来说通常就是「本学期还没有数据」，不能再显示成连接失败。
const ZF_AUTH_MARKS: string[] = ['登录已超时', '登录已失效', '请重新登录', '尚未登录'];
const ZF_PAGE_MARKS: string[] = ['系统错误提示', 'Runtime Error', '服务器错误'];

// 业务仓储：会话换取 → 抓取页面 → 解析 → 写入数据仓库与离线缓存。
// 课表走 jwcxk（树维 EAMS），成绩 / 考试 / 平时成绩 / 选课结果 / 学习进度走正方 ZF（?sid= 体系）。
export class JwRepository {
  // 正方页面 url：所有请求都带 sid，缺 sid 直接判未登录，不发无效请求。
  static zfUrl(path: string): string {
    const sid: string = AppState.get().session.getZfSid();
    return sid.length > 0
      ? AppConst.ZF_ORIGIN + '/' + path + '?sid=' + sid
      : AppConst.ZF_ORIGIN + '/' + path;
  }

  static hasSid(): boolean {
    return AppState.get().session.getZfSid().length > 0;
  }

  static readonly NEED_LOGIN: string = '尚未登录教务系统，请先在「我的」页登录';

  private static assertPage(html: string, path: string): void {
    for (let i: number = 0; i < ZF_AUTH_MARKS.length; i++) {
      if (html.indexOf(ZF_AUTH_MARKS[i]) >= 0) {
        throw new Error('教务会话已失效（需要重新登录）');
      }
    }
    for (let i: number = 0; i < ZF_PAGE_MARKS.length; i++) {
      if (html.indexOf(ZF_PAGE_MARKS[i]) >= 0) {
        throw new Error('教务页面异常（' + path + '）');
      }
    }
  }

  private static authBroken(msg: string): boolean {
    return msg.indexOf('尚未登录') >= 0 ||
      msg.indexOf('会话已失效') >= 0 ||
      msg.indexOf('登录已失效') >= 0;
  }

  private static pageBroken(msg: string): boolean {
    return msg.indexOf('教务页面异常') >= 0;
  }

  private static ctx(): Context | null {
    try {
      return AppState.get().context();
    } catch (e) {
      return null;
    }
  }

  // 正方 GET：会话换取 + 有效性校验都在这里收口。
  private static async zfGet(path: string, opt: RequestOpt): Promise<string> {
    await AppState.get().session.require(AuthSystem.ZF);
    const resp: HttpResponse = await AppState.get().client.get(JwRepository.zfUrl(path), opt);
    DiagLog.addPage('正方GET', path + ' → ' + resp.code, resp.body);
    if (resp.code < 200 || resp.code >= 400) {
      throw new Error('教务请求失败 ' + resp.code + '（会话可能被踢）');
    }
    JwRepository.assertPage(resp.body, path);
    return resp.body;
  }

  private static async zfPostBack(path: string, pageHtml: string, target: string,
                                  extra: Map<string, string>, opt: RequestOpt): Promise<string> {
    const form: Map<string, string> = ZfForm.formBody(pageHtml, target, '', extra);
    if (!ZfForm.hasViewState(form)) {
      throw new Error('页面缺少 __VIEWSTATE，无法回发（' + path + '）');
    }
    await AppState.get().session.require(AuthSystem.ZF);
    const resp: HttpResponse = await AppState.get().client.postForm(
      JwRepository.zfUrl(path), form, opt);
    DiagLog.addPage('正方POST', path + ' → ' + resp.code + ' target=' + target, resp.body);
    if (resp.code < 200 || resp.code >= 400) {
      throw new Error('教务回发失败 ' + resp.code + '（会话可能被踢）');
    }
    JwRepository.assertPage(resp.body, path);
    return resp.body;
  }

  private static scheduleRefreshSeq: number = 0;

  // ─────────────────────────── 课表（jwcxk 树维 EAMS）───────────────────────────
  // 与正方页面不同，jwcxk 是 JSON 接口，且会话只活在 WebView 里：
  // 必须先走一次 /student/sso/login 落地（pages/JwcxkWebPage.ets），应用侧才有有效 Cookie。
  // timeoutMs 是整次刷新的总时限：弱网/只连 5G 时不能一直卡在“刷新中”，超时后保留旧缓存并明确报错。
  static async refreshSchedule(timeoutMs: number = 12000): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    const seq: number = ++JwRepository.scheduleRefreshSeq;
    let timedOut: boolean = false;
    let timer: number = -1;
    const timeoutTask: Promise<void> = new Promise<void>(
      (_resolve: () => void, reject: (e: Error) => void): void => {
        timer = setTimeout((): void => {
          timedOut = true;
          reject(new Error('刷新超时（' + Math.round(timeoutMs / 1000).toString() +
            ' 秒），请确认已连接校园网或 VPN 后重试'));
        }, timeoutMs);
      });
    const work: Promise<void> = (async (): Promise<void> => {
      await AppState.get().session.require(AuthSystem.JWCXK);
      if (timedOut || seq !== JwRepository.scheduleRefreshSeq) {
        return;
      }
      const r: ScheduleResult = await JwcxkApi.fetch();
      if (timedOut || seq !== JwRepository.scheduleRefreshSeq) {
        return;
      }
      await JwRepository.applySchedule(r);
    })();
    // 超时后后台请求可能还会晚到：吞掉异常，并靠 timedOut / seq 阻止它覆盖后续状态。
    work.catch((): void => {});
    try {
      await Promise.race([work, timeoutTask]);
    } catch (e) {
      if (seq !== JwRepository.scheduleRefreshSeq) {
        return;
      }
      const msg: string = (e instanceof Error) ? e.message : '课表加载失败';
      store.scheduleError = msg;
      // 会话失效、找不到学期、结构变化，唯一的恢复手段都是重走一次课表 SSO，
      // 所以这些都标记为「需要登录」，由课表页自动拉起登录页。
      store.scheduleNeedAuth = msg.indexOf('会话已失效') >= 0 ||
        msg.indexOf('登录') >= 0 || msg.indexOf('401') >= 0 ||
        msg.indexOf('未找到可用学期') >= 0 || msg.indexOf('结构可能已变化') >= 0;
      DiagLog.add('课表失败', msg);
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
    }
  }

  // 课表落地（不管是应用侧直连还是 WebView 抓取，都走这里收尾，保证状态一致）
  static async applySchedule(r: ScheduleResult): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    const ctx: Context | null = JwRepository.ctx();
    if (ctx !== null) {
      await store.saveSchedule(ctx, r);
    } else {
      store.schedule = r;
      store.lastScheduleTs = Date.now();
    }
    store.scheduleError = r.blocks.length === 0 ? '课表为空（该学期可能没有排课）' : '';
    store.scheduleNeedAuth = false;
    DiagLog.add('课表', r.semesterLabel + ' 第' + r.weekIndex + '周 · 课程块 ' + r.blocks.length);
  }

  // ─────────────────────────── 成绩（正方全学期成绩单）───────────────────────────
  static async refreshScores(): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.scoreError = JwRepository.NEED_LOGIN;
      return;
    }
    const path: string = AppConst.ZF_ELECT_SCORE;
    try {
      let html: string = await JwRepository.zfGet(path, slowOpt());
      let doc: HtmlDoc = HtmlDoc.parse(html);
      const termName: string = ZfForm.findSelectName(doc, 'ddlItem');
      if (termName.length > 0) {
        const extra: Map<string, string> = new Map<string, string>();
        extra.set(termName, '-1');
        html = await JwRepository.zfPostBack(path, html, termName, extra, bulkOpt());
        doc = HtmlDoc.parse(html);
      }
      const sizeName: string = ZfForm.findSelectName(doc, 'ddlChangePageSize');
      if (sizeName.length > 0) {
        const extra2: Map<string, string> = new Map<string, string>();
        if (termName.length > 0) {
          extra2.set(termName, '-1');
        }
        extra2.set(sizeName, '0');
        html = await JwRepository.zfPostBack(path, html, sizeName, extra2, bulkOpt());
      }
      const r: ScoreResult = ScoreParser.parse(html, store.enrollYear);
      // 解析不出行时不要写盘：否则一次失败的抓取会把上一份有效成绩覆盖成空表，
      // 页面显示成「缓存时间还在、内容却空」的假成功。
      if (r.items.length > 0) {
        await store.saveScores(AppState.get().context(), r);
      }
      store.scoreError = r.items.length === 0
        ? '未解析到成绩记录（原文 len=' + html.length.toString() +
          ' · 含课程名称=' + (html.indexOf('课程名称') >= 0 ? '是' : '否') + '）'
        : '';
      DiagLog.add('成绩', '解析 ' + r.items.length + ' 条 · GPA ' + r.gpa +
        ' · len=' + html.length.toString() +
        ' · 课程名称=' + (html.indexOf('课程名称') >= 0 ? '有' : '无') +
        ' · 表格=' + (html.match(/<table/g) === null ? '0' : (html.match(/<table/g) as RegExpMatchArray).length.toString()));
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '成绩加载失败';
      if (JwRepository.authBroken(msg)) {
        store.scoreError = JwRepository.NEED_LOGIN;
      } else if (JwRepository.pageBroken(msg)) {
        // 成绩查询页对新生常直接回 Runtime Error（服务端无数据时的旧页面），
        // 这属于「没有成绩」，不是连接失败；交给页面显示本学期暂无成绩。
        store.scoreError = '未解析到成绩记录（教务页面暂时没有返回成绩数据）';
      } else {
        store.scoreError = msg;
      }
      DiagLog.add('成绩失败', msg);
    }
  }

  // ─────────────────────────── 考试安排 ───────────────────────────
  static async refreshExams(): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.examError = JwRepository.NEED_LOGIN;
      return;
    }
    const path: string = AppConst.ZF_EXAM;
    try {
      let html: string = await JwRepository.zfGet(path, slowOpt());
      const doc: HtmlDoc = HtmlDoc.parse(html);
      const termName: string = ZfForm.findSelectName(doc, 'wucXndXq');
      if (termName.length > 0) {
        const extra: Map<string, string> = new Map<string, string>();
        extra.set(termName, '-1');
        const typeName: string = ZfForm.findSelectName(doc, 'wucExamType');
        if (typeName.length > 0) {
          extra.set(typeName, '-1');
        }
        // 教务这个回发会稳定回 500（Runtime Error，服务端自己的异常），
        // 但 GET 那一版页面里已经带了「当前学期」的考试安排表格。
        // 回发失败不能把整页判死，退回解析 GET 的结果，至少能看到本学期的考试。
        try {
          html = await JwRepository.zfPostBack(path, html, termName, extra, slowOpt());
        } catch (e) {
          DiagLog.add('考试', '学期回发失败，改用当前学期页面：' +
            ((e instanceof Error) ? e.message : '服务端 500'));
        }
      }
      const terms: string[] = DateUtil.termCandidates(store.enrollYear, new Date());
      const parsed: ExamItem[] = ExamParser.parse(html, terms);
      // 早前几次失败的抓取把「2026」「4」「2008-07-12」「座位 座位号」这类表格残渣存成了考试条目。
      // 只接收课程名不是纯数字/纯年份、且时间文本里带年份的记录，避免脏数据继续显示。
      const items: ExamItem[] = [];
      for (let i: number = 0; i < parsed.length; i++) {
        const it: ExamItem = parsed[i];
        const name: string = it.courseName.trim();
        if (name.length < 2 || name.indexOf('座位') >= 0 || name.indexOf('考场') >= 0) {
          continue;
        }
        if (/^[0-9\-\\/\\.]+$/.test(name)) {
          continue;
        }
        if (!new RegExp('20[0-9][0-9]').test(it.examTimeText)) {
          continue;
        }
        items.push(it);
      }
      if (items.length === 0) {
        // 解析不出真条目就把缓存清掉，宁可显示空态，也不留上次失败的表头残渣。
        await store.saveExams(AppState.get().context(), []);
        store.lastExamTs = 0;
        store.examError = '没解析到考试安排（原文 len=' + html.length.toString() +
          ' · 含「考试时间」=' + (html.indexOf('考试时间') >= 0 ? '是' : '否') + '）';
        DiagLog.add('考试', '0 条，已清缓存 · len=' + html.length.toString());
        return;
      }
      await store.saveExams(AppState.get().context(), items);
      store.examError = '';
      DiagLog.add('考试', '解析 ' + items.length + ' 条');
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '考试加载失败';
      if (JwRepository.authBroken(msg)) {
        store.examError = JwRepository.NEED_LOGIN;
      } else if (JwRepository.pageBroken(msg)) {
        // 和成绩页同理：考试安排页无数据时服务端可能回 Runtime Error，
        // 归到空态，不再把新生第一学期当成连接失败。
        store.examError = '没解析到考试安排（教务页面暂时没有返回考试数据）';
      } else {
        store.examError = msg;
      }
      DiagLog.add('考试失败', msg);
    }
  }

  // ─────────────────────────── 学生信息卡 ───────────────────────────
  // 卡片挂在平时成绩页 / 校外成绩页的页头；学生首页（wp_StudentIndex）本身没有。
  // 先试平时成绩页，没有再退校外成绩页。
  static async refreshStudentInfo(): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.studentError = JwRepository.NEED_LOGIN;
      return;
    }
    const paths: string[] = [AppConst.ZF_USUAL, AppConst.ZF_OTHER_SCORE];
    try {
      let info: StudentInfo | null = null;
      for (let i: number = 0; i < paths.length && info === null; i++) {
        const html: string = await JwRepository.zfGet(paths[i], slowOpt());
        info = StudentInfoParser.parse(html);
      }
      if (info === null) {
        store.studentError = '未解析到学生信息卡（页面结构可能已变化）';
        return;
      }
      const ctx: Context | null = JwRepository.ctx();
      if (ctx !== null) {
        await store.saveStudent(ctx, info);
      } else {
        store.student = info;
        store.lastStudentTs = Date.now();
      }
      store.studentError = '';
      DiagLog.add('学籍', '取到 ' + info.name + ' / ' + info.sno + ' · ' + info.college + ' ' + info.major);
    } catch (e) {
      store.studentError = (e instanceof Error) ? e.message : '学生信息加载失败';
      DiagLog.add('学籍失败', store.studentError);
    }
  }

  // ─────────────────────────── 学习进度（学分）───────────────────────────
  // 该页首屏直出全部模块表，无需回发。
  static async refreshProgress(): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.progressError = JwRepository.NEED_LOGIN;
      return;
    }
    try {
      const html: string = await JwRepository.zfGet(AppConst.ZF_PROGRESS, slowOpt());
      const r: LearnProgress = ProgressParser.parse(html);
      if (r.categories.length === 0) {
        store.progressError = '未解析到学分模块（页面结构可能已变化）';
        return;
      }
      const ctx: Context | null = JwRepository.ctx();
      if (ctx !== null) {
        await store.saveProgress(ctx, r);
      } else {
        store.progress = r;
        store.lastProgressTs = Date.now();
      }
      store.progressError = '';
    } catch (e) {
      store.progressError = (e instanceof Error) ? e.message : '学习进度加载失败';
    }
  }

  // ─────────────────────────── 平时成绩 ───────────────────────────
  // GET 首屏直出默认学期；换学期才回发（整页重渲染，慢速 client）。
  // term 传空 = 用页面默认学期。
  static async refreshUsual(term: string): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.usualError = JwRepository.NEED_LOGIN;
      return;
    }
    const path: string = AppConst.ZF_USUAL;
    try {
      let html: string = await JwRepository.zfGet(path, slowOpt());
      const doc: HtmlDoc = HtmlDoc.parse(html);
      const sel: HtmlNode | null = ZfForm.findSelect(doc, 'wucXndXq');
      if (sel !== null && term.length > 0) {
        const name: string = sel.attr('name');
        const current: string = ZfForm.selectedValue(sel);
        if (name.length > 0 && term !== current) {
          const extra: Map<string, string> = new Map<string, string>();
          extra.set(name, term);
          html = await JwRepository.zfPostBack(path, html, name, extra, slowOpt());
        }
      }
      const page: UsualPage = UsualScoreParser.parse(html);
      const ctx: Context | null = JwRepository.ctx();
      if (ctx !== null) {
        await store.saveUsual(ctx, page.courses);
      } else {
        store.usualCourses = page.courses;
        store.lastUsualTs = Date.now();
      }
      // 学期码 → 名称，供页面下拉显示（缓存态靠数据自身还原，无需持久化）
      store.usualTermMap = page.termMap;
      store.usualSelectedTerm = page.selectedTerm;
      store.usualError = page.courses.length === 0
        ? '未解析到平时成绩（该学期可能无记录）' : '';
    } catch (e) {
      store.usualError = (e instanceof Error) ? e.message : '平时成绩加载失败';
    }
  }

  // ─────────────────────────── 选课结果 ───────────────────────────
  // GET 首屏即直出默认学期全部数据；仅当显式切学期/来源或总数超单页时才回发。
  static async refreshElect(term: string, source: string): Promise<void> {
    const store: JwDataStore = JwDataStore.get();
    if (!JwRepository.hasSid()) {
      store.electError = JwRepository.NEED_LOGIN;
      return;
    }
    const path: string = AppConst.ZF_ELECT;
    try {
      let html: string = await JwRepository.zfGet(path, slowOpt());
      let doc: HtmlDoc = HtmlDoc.parse(html);
      const termName: string = ZfForm.findSelectName(doc, 'wucXndXq');
      const sourceName: string = ZfForm.findSelectName(doc, 'wucTaskSource');
      const termSel: HtmlNode | null = ZfForm.findSelect(doc, 'wucXndXq');
      const sourceSel: HtmlNode | null = ZfForm.findSelect(doc, 'wucTaskSource');
      const curTerm: string = termSel === null ? '' : ZfForm.selectedValue(termSel);
      const curSource: string = sourceSel === null ? '' : ZfForm.selectedValue(sourceSel);

      const switchTerm: boolean = term.length > 0 && term !== curTerm && termName.length > 0;
      const switchSource: boolean = source.length > 0 && source !== curSource && sourceName.length > 0;
      if (switchTerm || switchSource) {
        const target: string = switchTerm ? termName : sourceName;
        const extra: Map<string, string> = new Map<string, string>();
        if (termName.length > 0) {
          extra.set(termName, term.length > 0 ? term : curTerm);
        }
        if (sourceName.length > 0) {
          extra.set(sourceName, source.length > 0 ? source : curSource);
        }
        html = await JwRepository.zfPostBack(path, html, target, extra, slowOpt());
        doc = HtmlDoc.parse(html);
      }

      let page: ElectPage = ElectResultParser.parse(html);
      // 分页兜底：默认每页 30 条，「共 N 条」大于当前行数就切「全部(0)」。
      if (page.courses.length < page.totalCount) {
        const sizeName: string = ZfForm.findSelectName(doc, 'ddlChangePageSize');
        if (sizeName.length > 0) {
          const extra2: Map<string, string> = new Map<string, string>();
          if (termName.length > 0) {
            extra2.set(termName, term.length > 0 ? term : curTerm);
          }
          if (sourceName.length > 0) {
            extra2.set(sourceName, source.length > 0 ? source : curSource);
          }
          const pageName: string = ZfForm.findSelectName(doc, 'ddlChangePage');
          if (pageName.length > 0) {
            extra2.set(pageName, '1');
          }
          extra2.set(sizeName, '0');
          const html2: string = await JwRepository.zfPostBack(path, html, sizeName, extra2, bulkOpt());
          page = ElectResultParser.parse(html2);
        }
      }

      const ctx: Context | null = JwRepository.ctx();
      const rows: ElectRow[] = page.courses;
      if (ctx !== null) {
        await store.saveElect(ctx, rows, page.totalCount);
      } else {
        store.electRows = rows;
        store.electTotalCount = page.totalCount;
        store.lastElectTs = Date.now();
      }
      store.electTermOptions = JwRepository.optionsOf(page.termMap);
      store.electSourceOptions = JwRepository.optionsOf(page.sourceMap);
      store.electSelectedTerm = page.selectedTerm;
      store.electSelectedSource = page.selectedSource;
      store.electError = rows.length === 0 ? '该筛选条件下没有选课记录' : '';
    } catch (e) {
      store.electError = (e instanceof Error) ? e.message : '选课结果加载失败';
    }
  }

  private static optionsOf(m: Map<string, string>): SelectOption[] {
    const out: SelectOption[] = [];
    m.forEach((label: string, value: string): void => {
      out.push({ value: value, label: label });
    });
    return out;
  }
}
