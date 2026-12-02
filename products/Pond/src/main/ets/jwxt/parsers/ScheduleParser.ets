import { ScheduleCellInfo, SectionTimeInfo } from '../../model/JwModels';
import { ScheduleItemRaw, SectionItemRaw } from '../../model/JwRawModels';
import { COURSE_CELL_DEFAULT_BG } from '../../theme/AppColors';
import {
  firstSegment,
  weeksPart,
  teacherPart,
  splitSegments,
  segmentWeeksText,
  segmentTeacher,
  parseWeeksBitmap,
  unionBitmaps
} from './TextSplit';

export function parseScheduleCells(items?: ScheduleItemRaw[]): ScheduleCellInfo[] {
  const list: ScheduleCellInfo[] = [];
  if (items === undefined) {
    return list;
  }
  for (const item of items) {
    if (item.courseName === undefined || item.dayOfWeek === undefined || item.beginSection === undefined) {
      continue;
    }
    const mergedBitmap: string = item.week ?? '';
    const segments: string[] = splitSegments(item.weeksAndTeachers ?? '');
    const split: ScheduleCellInfo[] | null =
      segments.length > 1 && mergedBitmap.length > 0 ? splitSegmentCells(item, segments, mergedBitmap) : null;
    if (split !== null) {
      for (const cell of split) {
        list.push(cell);
      }
    } else {
      list.push(mergedCell(item));
    }
  }
  return list;
}

/** 单段项（或多段拆分校验失败的回退）：位图取接口 week，教师/地点取第一段 */
function mergedCell(item: ScheduleItemRaw): ScheduleCellInfo {
  const cell: ScheduleCellInfo = new ScheduleCellInfo();
  cell.courseName = item.courseName ?? '';
  cell.dayOfWeek = item.dayOfWeek ?? 1;
  cell.startSection = item.beginSection ?? 1;
  cell.endSection = item.endSection ?? item.beginSection ?? 1;
  cell.weekBitmap = item.week ?? '';
  cell.startTime = item.beginTime ?? '';
  cell.endTime = item.endTime ?? '';
  cell.location = firstSegment(item.placeName ?? '', ';');
  cell.colorHex = item.color ?? COURSE_CELL_DEFAULT_BG;
  cell.courseSerialNo = item.courseSerialNo ?? '';
  const wt: string = item.weeksAndTeachers ?? '';
  cell.weeksText = weeksPart(wt);
  cell.teacher = teacherPart(wt);
  return cell;
}

/**
 * 多段项（weeksAndTeachers 含 ';'）拆分为逐段课程块：每段独立位图/周次文本/教师/地点。
 * 校验失败（任一段周次解析失败、段间周次重叠、并集与接口 week 位图不一致）返回 null，回退合并单条。
 */
function splitSegmentCells(item: ScheduleItemRaw, segments: string[],
  mergedBitmap: string): ScheduleCellInfo[] | null {
  const places: string[] = splitSegments(item.placeName ?? '');
  const cells: ScheduleCellInfo[] = [];
  const bitmaps: string[] = [];
  const seenWeeks: Set<number> = new Set<number>();
  for (let i: number = 0; i < segments.length; i++) {
    const weeksText: string = segmentWeeksText(segments[i]);
    const bitmap: string | null = parseWeeksBitmap(weeksText);
    if (bitmap === null) {
      return null;
    }
    for (let w: number = 1; w <= bitmap.length; w++) {
      if (bitmap.charAt(w - 1) === '1') {
        if (seenWeeks.has(w)) {
          return null;
        }
        seenWeeks.add(w);
      }
    }
    const cell: ScheduleCellInfo = new ScheduleCellInfo();
    cell.courseName = item.courseName ?? '';
    cell.dayOfWeek = item.dayOfWeek ?? 1;
    cell.startSection = item.beginSection ?? 1;
    cell.endSection = item.endSection ?? item.beginSection ?? 1;
    cell.weekBitmap = bitmap;
    cell.startTime = item.beginTime ?? '';
    cell.endTime = item.endTime ?? '';
    cell.location = i < places.length ? places[i] : (places.length > 0 ? places[0] : '');
    cell.colorHex = item.color ?? COURSE_CELL_DEFAULT_BG;
    cell.courseSerialNo = item.courseSerialNo ?? '';
    cell.weeksText = weeksText;
    cell.teacher = segmentTeacher(segments[i]);
    cells.push(cell);
    bitmaps.push(bitmap);
  }
  if (!bitmapEquals(unionBitmaps(bitmaps), mergedBitmap)) {
    return null;
  }
  return cells;
}

/** 位图按位比较（短的一方末尾按 '0' 补齐） */
function bitmapEquals(a: string, b: string): boolean {
  const len: number = Math.max(a.length, b.length);
  for (let i: number = 0; i < len; i++) {
    const ca: string = i < a.length ? a.charAt(i) : '0';
    const cb: string = i < b.length ? b.charAt(i) : '0';
    if (ca !== cb) {
      return false;
    }
  }
  return true;
}

/**
 * 节次列表：优先取接口 getMySectionList；接口缺失时按课表节次范围推导。
 * 时间文本取该节次第一节课的开始时间（来自课表接口）。
 */
export function parseSections(cells: ScheduleCellInfo[], items?: SectionItemRaw[]): SectionTimeInfo[] {
  const list: SectionTimeInfo[] = [];
  if (items !== undefined && items.length > 0) {
    for (const item of items) {
      const s: SectionTimeInfo = new SectionTimeInfo();
      s.section = item.code ?? 0;
      s.name = item.name ?? '';
      s.timeText = sectionStartTime(cells, s.section);
      list.push(s);
    }
    return list;
  }
  let maxSection: number = 0;
  for (const cell of cells) {
    if (cell.endSection > maxSection) {
      maxSection = cell.endSection;
    }
  }
  for (let i: number = 1; i <= maxSection; i++) {
    const s: SectionTimeInfo = new SectionTimeInfo();
    s.section = i;
    s.name = '第' + i + '节';
    s.timeText = sectionStartTime(cells, i);
    list.push(s);
  }
  return list;
}

export function sectionStartTime(cells: ScheduleCellInfo[], section: number): string {
  for (const cell of cells) {
    if (cell.startSection === section && cell.startTime.length > 0) {
      return cell.startTime;
    }
  }
  return '';
}
