import { FinalExamEntry, PlanCategory, PlanCourse, TermStatus } from '../model/JwModels';
import { ExamAddCandidate, ExamCourseItem } from './SettingsExamCards';

/**
 * 期末倒计时页纯逻辑（自 SettingsView 拆出，工单 #5）：
 * 考试课列表构建、添加科目候选、空态文案与已设条目排序；
 * 方法体自 SettingsView 原样搬移（this.* 状态改为显式传参），行为不变。
 */
export class SettingsExamLogic {
  /** 该课程已设的期末考试时间（未设置返回空串） */
  static examDateOfCourse(finalExams: FinalExamEntry[], courseName: string): string {
    const found: FinalExamEntry | undefined = finalExams
      .find((e: FinalExamEntry): boolean => e.courseName === courseName);
    return found !== undefined ? found.examDate : '';
  }

  /** 培养计划本学期课程查询（按课程名），未找到返回 null */
  static planCourseOf(trainingPlan: PlanCategory[], termStatus: TermStatus,
    courseName: string): PlanCourse | null {
    const termCode: string = termStatus.termCode;
    for (const category of trainingPlan) {
      for (const course of category.courses) {
        if (course.courseName === courseName && course.plannedTerm === termCode) {
          return course;
        }
      }
    }
    return null;
  }

  /**
   * 期末倒计时考试课列表：本学期培养计划中考核方式为"考试"的课程（去重），
   * 追加已设置时间但不在上述列表的课程（便于查看与清除），
   * 已设时间的课程排前面并按考试时间升序，未设置的保持计划顺序在后。
   */
  static examCourseItems(trainingPlan: PlanCategory[], termStatus: TermStatus,
    finalExams: FinalExamEntry[]): ExamCourseItem[] {
    const items: ExamCourseItem[] = [];
    const seen: string[] = [];
    const termCode: string = termStatus.termCode;
    for (const category of trainingPlan) {
      for (const course of category.courses) {
        if (course.examTypeText !== '考试' || course.plannedTerm !== termCode) {
          continue;
        }
        if (seen.indexOf(course.courseName) >= 0) {
          continue;
        }
        seen.push(course.courseName);
        const item: ExamCourseItem = new ExamCourseItem();
        item.courseName = course.courseName;
        item.subtitle = course.credit + '学分 · ' + course.natureText;
        item.examDate = SettingsExamLogic.examDateOfCourse(finalExams, course.courseName);
        items.push(item);
      }
    }
    for (const entry of finalExams) {
      if (seen.indexOf(entry.courseName) >= 0) {
        continue;
      }
      seen.push(entry.courseName);
      const item: ExamCourseItem = new ExamCourseItem();
      item.courseName = entry.courseName;
      const planCourse: PlanCourse | null =
        SettingsExamLogic.planCourseOf(trainingPlan, termStatus, entry.courseName);
      if (planCourse !== null) {
        item.subtitle = planCourse.credit + '学分 · ' + planCourse.natureText
          + ' · ' + planCourse.examTypeText;
      } else {
        item.subtitle = '不在本学期培养计划考试课中';
      }
      item.examDate = entry.examDate;
      items.push(item);
    }
    items.sort((a: ExamCourseItem, b: ExamCourseItem): number => {
      const aSet: boolean = a.examDate.length > 0;
      const bSet: boolean = b.examDate.length > 0;
      if (aSet !== bSet) {
        return aSet ? -1 : 1;
      }
      if (aSet) {
        return a.examDate < b.examDate ? -1 : (a.examDate > b.examDate ? 1 : 0);
      }
      return 0;
    });
    return items;
  }

  /** 考试课列表空态文案：按数据来源区分引导 */
  static examEmptyText(trainingPlan: PlanCategory[], termStatus: TermStatus): string {
    if (trainingPlan.length === 0) {
      return '登录教务系统后同步培养计划，本学期考试课将显示在这里';
    }
    if (termStatus.termCode.length === 0) {
      return '暂无法确定当前学期，登录教务系统后显示本学期考试课';
    }
    return '本学期培养计划中没有考核方式为"考试"的课程';
  }

  /** 添加科目候选列表：本学期培养计划中考核方式非"考试"的课程，排除已在列表中的科目 */
  static examAddCandidates(trainingPlan: PlanCategory[], termStatus: TermStatus,
    finalExams: FinalExamEntry[]): ExamAddCandidate[] {
    const excluded: string[] = [];
    for (const item of SettingsExamLogic.examCourseItems(trainingPlan, termStatus, finalExams)) {
      excluded.push(item.courseName);
    }
    const candidates: ExamAddCandidate[] = [];
    const seen: string[] = [];
    const termCode: string = termStatus.termCode;
    for (const category of trainingPlan) {
      for (const course of category.courses) {
        if (course.plannedTerm !== termCode || course.examTypeText === '考试') {
          continue;
        }
        if (excluded.indexOf(course.courseName) >= 0 || seen.indexOf(course.courseName) >= 0) {
          continue;
        }
        seen.push(course.courseName);
        const candidate: ExamAddCandidate = new ExamAddCandidate();
        candidate.courseName = course.courseName;
        candidate.subtitle = course.credit + '学分 · ' + course.natureText
          + ' · ' + course.examTypeText;
        candidates.push(candidate);
      }
    }
    return candidates;
  }

  /** 添加科目候选列表空态文案：按数据来源区分引导 */
  static examAddEmptyText(trainingPlan: PlanCategory[], termStatus: TermStatus): string {
    if (trainingPlan.length === 0) {
      return '登录教务系统后同步培养计划，可从中添加科目';
    }
    if (termStatus.termCode.length === 0) {
      return '暂无法确定当前学期，登录教务系统后可添加科目';
    }
    return '本学期培养计划中已没有其他可添加的科目';
  }

  /** 已设考试时间的条目（按考试时间升序），供分享/碰一碰发送共用 */
  static sortedExamEntries(finalExams: FinalExamEntry[]): FinalExamEntry[] {
    return finalExams
      .filter((entry: FinalExamEntry): boolean => entry.examDate.length > 0)
      .sort((a: FinalExamEntry, b: FinalExamEntry): number =>
        a.examDate < b.examDate ? -1 : (a.examDate > b.examDate ? 1 : 0));
  }
}
