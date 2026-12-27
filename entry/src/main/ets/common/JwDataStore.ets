import { ScheduleResult } from '../core/jwcxk/ScheduleParser';
import { ScoreResult } from '../core/jw/ScoreParser';
import { ExamItem } from '../core/jw/ExamParser';
import { LearnProgress, UsualCourse, ElectRow } from '../core/jw/ZfParsers';
import { StudentInfo } from '../core/jw/StudentInfoParser';
import { SelectOption } from '../core/jw/ZfForm';
import { DemoSeed } from '../core/DemoSeed';
import { FileUtil } from '../util/FileUtil';
import { Context } from '@kit.AbilityKit';
import { CardData } from './CardData';

interface CachePayload<T> {
  ts: number;
  data: T;
}

// 全局数据仓库：持有已解析的课表 / 成绩 / 考试，并提供应用私有目录下的离线缓存。
// 离线优先：进入页面先读缓存展示，手动刷新才联网。
export class JwDataStore {
  private static instance: JwDataStore | null = null;

  schedule: ScheduleResult | null = null;
  scores: ScoreResult | null = null;
  exams: ExamItem[] = [];

  // —— 正方(ZF)子系统页面数据：仅来自真实抓取，不参与演示填充 ——
  student: StudentInfo | null = null;
  lastStudentTs: number = 0;
  studentError: string = '';
  progress: LearnProgress | null = null;
  usualCourses: UsualCourse[] = [];
  electRows: ElectRow[] = [];
  // 选课结果「共 N 条」（服务端统计，用于校验是否只拿到首页）
  electTotalCount: number = 0;

  // 服务端下拉选项（只在抓取当次可得，不持久化；缓存态由数据自身还原）
  usualTermMap: Map<string, string> = new Map<string, string>();
  usualSelectedTerm: string = '';
  electTermOptions: SelectOption[] = [];
  electSourceOptions: SelectOption[] = [];
  electSelectedTerm: string = '';
  electSelectedSource: string = '';

  lastScheduleTs: number = 0;
  lastScoreTs: number = 0;
  lastExamTs: number = 0;
  lastProgressTs: number = 0;
  lastUsualTs: number = 0;
  lastElectTs: number = 0;

  scheduleError: string = '';
  // 课表失败原因是「课表系统未登录」时置真，课表页据此显示「登录课表系统」按钮。
  scheduleNeedAuth: boolean = false;
  scoreError: string = '';
  examError: string = '';
  progressError: string = '';
  usualError: string = '';
  electError: string = '';

  // 演示数据开关：默认**关闭**。开了会填充示例课表/成绩/考试，很容易让人误以为已经抓到真数据，
  // 所以只在「我的」页手动开启，用于离线看界面。「我的」页可实时切换。
  demoOn: boolean = false;
  isDemo: boolean = false;

  // 入学年份，用于学期裁剪（成绩 / 考试口径一致）。默认 2022，可在「我的」页后续提供设置。
  enrollYear: number = 2022;

  constructor() {
    if (this.demoOn) {
      this.seedDemo();
    }
  }

  static get(): JwDataStore {
    if (JwDataStore.instance === null) {
      JwDataStore.instance = new JwDataStore();
    }
    return JwDataStore.instance;
  }

  // 填充演示数据（仅当当前无真实数据时生效，避免覆盖已联网的缓存）。
  seedDemo(): void {
    if (this.schedule === null) {
      this.schedule = DemoSeed.schedule();
      this.lastScheduleTs = Date.now();
    }
    if (this.scores === null) {
      this.scores = DemoSeed.scores();
      this.lastScoreTs = Date.now();
    }
    if (this.exams.length === 0) {
      this.exams = DemoSeed.exams();
      this.lastExamTs = Date.now();
    }
    this.isDemo = true;
  }

  // 清空演示数据回退到占位态。
  clearDemo(): void {
    this.schedule = null;
    this.scores = null;
    this.exams = [];
    this.lastScheduleTs = 0;
    this.lastScoreTs = 0;
    this.lastExamTs = 0;
    this.isDemo = false;
  }

  // 退出登录：正方子系统数据一律作废，避免换账号后串数据。
  clearZf(): void {
    this.student = null;
    this.lastStudentTs = 0;
    this.studentError = '';
    this.progress = null;
    this.usualCourses = [];
    this.electRows = [];
    this.electTotalCount = 0;
    this.usualTermMap = new Map<string, string>();
    this.usualSelectedTerm = '';
    this.electTermOptions = [];
    this.electSourceOptions = [];
    this.electSelectedTerm = '';
    this.electSelectedSource = '';
    this.lastProgressTs = 0;
    this.lastUsualTs = 0;
    this.lastElectTs = 0;
    this.progressError = '';
    this.usualError = '';
    this.electError = '';
  }

  toggleDemo(): void {
    if (this.demoOn) {
      this.demoOn = false;
      this.clearDemo();
    } else {
      this.demoOn = true;
      this.seedDemo();
    }
  }

  async loadCache(ctx: Context): Promise<void> {
    const dir: string = ctx.filesDir + '/cache';
    FileUtil.ensureDir(dir);
    this.schedule = JwDataStore.readJson<ScheduleResult>(dir + '/schedule.json', this.schedule);
    this.lastScheduleTs = JwDataStore.readTs(dir + '/schedule.json');
    this.scores = JwDataStore.readJson<ScoreResult>(dir + '/scores.json', this.scores);
    this.lastScoreTs = JwDataStore.readTs(dir + '/scores.json');
    // 早前失败的抓取会留下「有缓存时间、内容为空」的假缓存，读回时直接作废。
    if (this.scores !== null && this.scores.items.length === 0) {
      this.scores = null;
      this.lastScoreTs = 0;
    }
    const ex: ExamItem[] | null = JwDataStore.readJson<ExamItem[]>(dir + '/exams.json', null);
    if (ex !== null) {
      // 读回时按同一套规则过滤一遍，全被过滤掉就当作没有缓存。
      const keep: ExamItem[] = [];
      for (let i: number = 0; i < ex.length; i++) {
        const name: string = ex[i].courseName.trim();
        if (name.length < 2 || name.indexOf('座位') >= 0 || name.indexOf('考场') >= 0) {
          continue;
        }
        if (/^[0-9\-\\/\\.]+$/.test(name)) {
          continue;
        }
        // 只有带真实年份时间的才是考试条目；表头/字段名那类残渣一律丢掉。
        if (!new RegExp('20[0-9][0-9]').test(ex[i].examTimeText)) {
          continue;
        }
        keep.push(ex[i]);
      }
      this.exams = keep;
    }
    this.lastExamTs = JwDataStore.readTs(dir + '/exams.json');

    this.progress = JwDataStore.readJson<LearnProgress>(dir + '/progress.json', this.progress);
    this.lastProgressTs = JwDataStore.readTs(dir + '/progress.json');
    this.student = JwDataStore.readJson<StudentInfo>(dir + '/student.json', this.student);
    this.lastStudentTs = JwDataStore.readTs(dir + '/student.json');
    const uc: UsualCourse[] | null = JwDataStore.readJson<UsualCourse[]>(dir + '/usual.json', null);
    if (uc !== null) {
      this.usualCourses = uc;
    }
    this.lastUsualTs = JwDataStore.readTs(dir + '/usual.json');
    const er: ElectRow[] | null = JwDataStore.readJson<ElectRow[]>(dir + '/elect.json', null);
    if (er !== null) {
      this.electRows = er;
    }
    this.lastElectTs = JwDataStore.readTs(dir + '/elect.json');
  }

  async saveSchedule(ctx: Context, data: ScheduleResult): Promise<void> {
    this.schedule = data;
    this.lastScheduleTs = Date.now();
    await this.write(ctx, 'schedule.json', data, this.lastScheduleTs);
    // 课表刷新后顺手把桌面卡片也推一遍，免得卡片还挂着上周的课
    await CardData.push(ctx.filesDir);
  }

  async saveScores(ctx: Context, data: ScoreResult): Promise<void> {
    this.scores = data;
    this.lastScoreTs = Date.now();
    await this.write(ctx, 'scores.json', data, this.lastScoreTs);
  }

  async saveExams(ctx: Context, data: ExamItem[]): Promise<void> {
    this.exams = data;
    this.lastExamTs = Date.now();
    await this.write(ctx, 'exams.json', data, this.lastExamTs);
  }

  async saveStudent(ctx: Context, data: StudentInfo): Promise<void> {
    this.student = data;
    this.lastStudentTs = Date.now();
    await this.tryWrite(ctx, 'student.json', data, this.lastStudentTs);
  }

  async saveProgress(ctx: Context, data: LearnProgress): Promise<void> {
    this.progress = data;
    this.lastProgressTs = Date.now();
    await this.tryWrite(ctx, 'progress.json', data, this.lastProgressTs);
  }

  async saveUsual(ctx: Context, data: UsualCourse[]): Promise<void> {
    this.usualCourses = data;
    this.lastUsualTs = Date.now();
    await this.tryWrite(ctx, 'usual.json', data, this.lastUsualTs);
  }

  async saveElect(ctx: Context, data: ElectRow[], total: number): Promise<void> {
    this.electRows = data;
    this.electTotalCount = total;
    this.lastElectTs = Date.now();
    await this.tryWrite(ctx, 'elect.json', data, this.lastElectTs);
  }

  // 缓存写盘失败不该让「已成功抓取并解析」的结果变成报错，这里只吞掉写异常。
  private async tryWrite(ctx: Context, name: string, data: Object, ts: number): Promise<void> {
    try {
      await this.write(ctx, name, data, ts);
    } catch (e) {
      // 忽略：内存态已更新，下次刷新会重试。
    }
  }

  // —— 由已加载数据派生的筛选项（服务端下拉只在抓取时可见，缓存态靠数据自身还原）——
  usualTermLabels(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.usualCourses.length; i++) {
      const t: string = this.usualCourses[i].termLabel;
      if (t.length > 0 && out.indexOf(t) < 0) {
        out.push(t);
      }
    }
    return out;
  }

  usualByTerm(label: string): UsualCourse[] {
    if (label.length === 0) {
      return this.usualCourses;
    }
    const out: UsualCourse[] = [];
    for (let i: number = 0; i < this.usualCourses.length; i++) {
      if (this.usualCourses[i].termLabel === label) {
        out.push(this.usualCourses[i]);
      }
    }
    return out;
  }

  electSources(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.electRows.length; i++) {
      const s: string = this.electRows[i].source;
      if (s.length > 0 && out.indexOf(s) < 0) {
        out.push(s);
      }
    }
    return out;
  }

  electBySource(source: string): ElectRow[] {
    if (source.length === 0) {
      return this.electRows;
    }
    const out: ElectRow[] = [];
    for (let i: number = 0; i < this.electRows.length; i++) {
      if (this.electRows[i].source === source) {
        out.push(this.electRows[i]);
      }
    }
    return out;
  }

  private async write(ctx: Context, name: string, data: Object, ts: number): Promise<void> {
    const dir: string = ctx.filesDir + '/cache';
    FileUtil.ensureDir(dir);
    const payload: CachePayload<Object> = { ts: ts, data: data };
    await FileUtil.writeText(dir + '/' + name, JSON.stringify(payload));
  }

  private static readJson<T>(path: string, fallback: T | null): T | null {
    const text: string = FileUtil.syncPeek(path);
    if (text.length === 0) {
      return fallback;
    }
    try {
      const obj: Object = JSON.parse(text);
      const p = obj as CachePayload<T>;
      return p.data;
    } catch (e) {
      return fallback;
    }
  }

  private static readTs(path: string): number {
    const text: string = FileUtil.syncPeek(path);
    if (text.length === 0) {
      return 0;
    }
    try {
      const obj: Object = JSON.parse(text);
      const p = obj as CachePayload<Object>;
      return p.ts;
    } catch (e) {
      return 0;
    }
  }
}
