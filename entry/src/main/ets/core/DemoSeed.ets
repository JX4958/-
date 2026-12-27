// 演示数据：在未登录（无真实教务缓存）时填充课表 / 成绩 / 考试，
// 让界面脱离「登录后加载」占位态，便于预览沉浸导航栏与真实卡片排版。
// 注意：数据为虚构示例，仅用于 UI 预览；真实数据由 CAS 登录后联网拉取覆盖。

import { ScheduleResult, CourseBlock } from './jwcxk/ScheduleParser';
import { ScoreResult, ScoreItem } from './jw/ScoreParser';
import { ExamItem } from './jw/ExamParser';

export class DemoSeed {
  static schedule(): ScheduleResult {
    const b = (weekday: number, startSection: number, sectionCount: number, courseName: string,
               teacher: string, room: string, weeks: string): CourseBlock => {
      return { weekday, startSection, sectionCount, courseName, teacher, room, weeks, timeText: '第' + startSection + '-' + (startSection + sectionCount - 1) + '节' };
    };
    const blocks: CourseBlock[] = [
      b(1, 1, 2, '高等数学A(一)', '张明华', '狮子山校区 三教305', '1-16周'),
      b(1, 3, 2, '大学英语(三)', '李雯', '狮子山校区 二教401', '1-16周'),
      b(1, 5, 2, '数据结构', '王建国', '狮子山校区 逸夫楼B203', '1-16周'),
      b(2, 1, 2, '线性代数', '陈晓东', '狮子山校区 三教208', '1-16周'),
      b(2, 3, 2, '马克思主义基本原理', '刘红', '狮子山校区 一教105', '1-14周'),
      b(2, 7, 2, '体育(篮球)', '赵强', '狮子山校区 体育馆', '1-16周'),
      b(3, 1, 2, '高等数学A(一)', '张明华', '狮子山校区 三教305', '1-16周'),
      b(3, 5, 2, '离散数学', '孙磊', '狮子山校区 逸夫楼B201', '1-16周'),
      b(3, 9, 2, '计算机网络', '周敏', '狮子山校区 逸夫楼A305', '1-16周'),
      b(4, 3, 2, '大学英语(三)', '李雯', '狮子山校区 二教401', '1-16周'),
      b(4, 5, 2, '数据结构实验', '王建国', '狮子山校区 软件楼302', '1-16周'),
      b(5, 1, 2, '马克思主义基本原理', '刘红', '狮子山校区 一教105', '1-14周'),
      b(5, 3, 2, '计算机网络', '周敏', '狮子山校区 逸夫楼A305', '1-16周'),
      b(5, 9, 2, '形势与政策', '校团委', '狮子山校区 音乐厅', '1-8周'),
      b(6, 1, 2, '日语(二外)', '小林由纪', '线上', '1-16周')
    ];
    return { blocks, term: '2025-2026-1', semesterLabel: '演示学期', weekIndex: 8, termStart: '' };
  }

  static scores(): ScoreResult {
    const s = (term: string, courseName: string, courseId: string, credit: string, score: string,
               gradePoint: string, category: string, retake: boolean = false): ScoreItem => {
      return { term, courseName, courseId, credit, score, gradePoint, category, retake };
    };
    const items: ScoreItem[] = [
      s('2025-2026-1', '高等数学A(一)', 'MATH1011', '5.0', '88', '3.7', '必修'),
      s('2025-2026-1', '大学英语(三)', 'ENG1003', '3.0', '92', '4.0', '必修'),
      s('2025-2026-1', '数据结构', 'CS2007', '4.0', '81', '3.3', '必修'),
      s('2025-2026-1', '线性代数', 'MATH1013', '3.0', '76', '2.7', '必修'),
      s('2025-2026-1', '马克思主义基本原理', 'POL1001', '3.0', '85', '3.7', '必修'),
      s('2025-2026-1', '体育(篮球)', 'PE1009', '1.0', '95', '4.0', '必修'),
      s('2024-2025-2', 'C语言程序设计', 'CS1001', '4.0', '90', '4.0', '必修'),
      s('2024-2025-2', '高等数学A(二)', 'MATH1012', '5.0', '79', '3.0', '必修'),
      s('2024-2025-2', '大学物理', 'PHY1002', '3.0', '65', '1.7', '必修'),
      s('2024-2025-2', '概率论与数理统计', 'MATH1020', '3.0', '72', '2.3', '必修'),
      s('2024-2025-1', '思想道德与法治', 'POL1000', '3.0', '88', '3.7', '必修'),
      s('2024-2025-1', '计算机科学导论', 'CS1000', '2.0', '93', '4.0', '必修'),
      s('2024-2025-1', '高等数学A(一)', 'MATH1011', '5.0', '55', '0.0', '必修', true)
    ];
    let gpa: string = '';
    let sumP: number = 0;
    let sumC: number = 0;
    for (let i: number = 0; i < items.length; i++) {
      const c: number = Number(items[i].credit);
      const p: number = Number(items[i].gradePoint);
      if (!isNaN(c) && c > 0 && !isNaN(p)) {
        sumP += p * c;
        sumC += c;
      }
    }
    if (sumC > 0) {
      gpa = (sumP / sumC).toFixed(2);
    }
    return { items, gpa };
  }

  static exams(): ExamItem[] {
    const now: number = Date.now();
    const day: number = 86400000;
    return [
      { courseName: '高等数学A(一)', examTimeText: '2026-01-12 09:00-11:00', examTs: now + 60 * day, room: '狮子山校区 三教401', seat: '23', term: '2025-2026-1' },
      { courseName: '大学英语(三)', examTimeText: '2026-01-09 14:30-16:30', examTs: now + 57 * day, room: '狮子山校区 二教302', seat: '11', term: '2025-2026-1' },
      { courseName: '数据结构', examTimeText: '2026-01-15 09:00-11:00', examTs: now + 63 * day, room: '狮子山校区 逸夫楼B105', seat: '07', term: '2025-2026-1' },
      { courseName: '线性代数', examTimeText: '2026-01-08 14:30-16:30', examTs: now + 56 * day, room: '狮子山校区 三教208', seat: '30', term: '2025-2026-1' }
    ];
  }
}
