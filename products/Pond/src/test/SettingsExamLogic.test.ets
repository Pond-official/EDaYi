import { describe, it, expect } from '@ohos/hypium';
import { SettingsExamLogic } from '../main/ets/view/SettingsExamLogic';
import { FinalExamEntry, PlanCategory, PlanCourse, TermStatus } from '../main/ets/model/JwModels';

function makeCourse(name: string, examType: string, term: string, credit: number): PlanCourse {
  const course: PlanCourse = new PlanCourse();
  course.courseName = name;
  course.examTypeText = examType;
  course.plannedTerm = term;
  course.credit = credit;
  course.natureText = '必修课';
  return course;
}

function makeCategory(courses: PlanCourse[]): PlanCategory {
  const category: PlanCategory = new PlanCategory();
  category.name = '专业基础课';
  category.courses = courses;
  return category;
}

function makeExam(name: string, date: string): FinalExamEntry {
  const entry: FinalExamEntry = new FinalExamEntry();
  entry.courseName = name;
  entry.examDate = date;
  return entry;
}

function makeTerm(code: string): TermStatus {
  const term: TermStatus = new TermStatus();
  term.termCode = code;
  return term;
}

export default function settingsExamLogicTest() {
  describe('SettingsExamLogic', () => {
    it('exam_course_items_filters_current_term_exam_and_sorts_set_first', 0, () => {
      const plan: PlanCategory[] = [makeCategory([
        makeCourse('内科学', '考试', '2025-2026-1', 5),
        makeCourse('外科学', '考试', '2025-2026-1', 4),
        makeCourse('体育', '考查', '2025-2026-1', 1),
        makeCourse('诊断学', '考试', '2024-2025-2', 3)
      ])];
      const exams: FinalExamEntry[] = [
        makeExam('外科学', '2026-01-08 09:00'),
        makeExam('内科学', '2026-01-06 14:30')
      ];
      const items = SettingsExamLogic.examCourseItems(plan, makeTerm('2025-2026-1'), exams);
      // 仅本学期考试课入选；已设时间排前并按时间升序
      expect(items.length).assertEqual(2);
      expect(items[0].courseName).assertEqual('内科学');
      expect(items[0].examDate).assertEqual('2026-01-06 14:30');
      expect(items[1].courseName).assertEqual('外科学');
      expect(items[1].examDate).assertEqual('2026-01-08 09:00');
    });

    it('exam_course_items_appends_set_course_not_in_plan', 0, () => {
      const plan: PlanCategory[] = [makeCategory([
        makeCourse('内科学', '考试', '2025-2026-1', 5)
      ])];
      const exams: FinalExamEntry[] = [makeExam('自定义科目', '2026-01-06 08:00')];
      const items = SettingsExamLogic.examCourseItems(plan, makeTerm('2025-2026-1'), exams);
      // 计划内未设时间的在后，计划外已设时间的在前
      expect(items.length).assertEqual(2);
      expect(items[0].courseName).assertEqual('自定义科目');
      expect(items[0].subtitle).assertEqual('不在本学期培养计划考试课中');
      expect(items[1].courseName).assertEqual('内科学');
      expect(items[1].examDate).assertEqual('');
    });

    it('exam_empty_text_by_data_source', 0, () => {
      const term: TermStatus = makeTerm('2025-2026-1');
      // 培养计划为空：引导同步
      expect(SettingsExamLogic.examEmptyText([], term))
        .assertEqual('登录教务系统后同步培养计划，本学期考试课将显示在这里');
      // 学期未知：引导登录
      expect(SettingsExamLogic.examEmptyText([makeCategory([])], makeTerm('')))
        .assertEqual('暂无法确定当前学期，登录教务系统后显示本学期考试课');
      // 有计划有学期但无考试课
      expect(SettingsExamLogic.examEmptyText([makeCategory([
        makeCourse('体育', '考查', '2025-2026-1', 1)
      ])], term))
        .assertEqual('本学期培养计划中没有考核方式为"考试"的课程');
    });

    it('exam_add_candidates_excludes_exam_and_listed_courses', 0, () => {
      const plan: PlanCategory[] = [makeCategory([
        makeCourse('内科学', '考试', '2025-2026-1', 5),
        makeCourse('体育', '考查', '2025-2026-1', 1),
        makeCourse('医学伦理学', '考查', '2025-2026-1', 1),
        makeCourse('诊断学', '考查', '2024-2025-2', 3)
      ])];
      const exams: FinalExamEntry[] = [makeExam('医学伦理学', '2026-01-06 08:00')];
      const candidates = SettingsExamLogic.examAddCandidates(plan, makeTerm('2025-2026-1'), exams);
      // 仅本学期非考试课且不在考试课列表中（含已设时间而列入的）
      expect(candidates.length).assertEqual(1);
      expect(candidates[0].courseName).assertEqual('体育');
    });

    it('exam_add_empty_text_by_data_source', 0, () => {
      const term: TermStatus = makeTerm('2025-2026-1');
      expect(SettingsExamLogic.examAddEmptyText([], term))
        .assertEqual('登录教务系统后同步培养计划，可从中添加科目');
      expect(SettingsExamLogic.examAddEmptyText([makeCategory([])], makeTerm('')))
        .assertEqual('暂无法确定当前学期，登录教务系统后可添加科目');
      expect(SettingsExamLogic.examAddEmptyText([makeCategory([
        makeCourse('内科学', '考试', '2025-2026-1', 5)
      ])], term))
        .assertEqual('本学期培养计划中已没有其他可添加的科目');
    });

    it('sorted_exam_entries_filters_unset_and_sorts_by_date', 0, () => {
      const exams: FinalExamEntry[] = [
        makeExam('外科学', '2026-01-08 09:00'),
        makeExam('内科学', ''),
        makeExam('诊断学', '2026-01-05 14:00')
      ];
      const sorted: FinalExamEntry[] = SettingsExamLogic.sortedExamEntries(exams);
      expect(sorted.length).assertEqual(2);
      expect(sorted[0].courseName).assertEqual('诊断学');
      expect(sorted[1].courseName).assertEqual('外科学');
    });
  });
}
