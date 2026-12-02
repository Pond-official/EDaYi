/** 文本切分工具：课表周次/教师/地点字段的分隔解析 */

export function firstSegment(text: string, separator: string): string {
  const idx: number = text.indexOf(separator);
  if (idx < 0) {
    return text;
  }
  return text.substring(0, idx).trim();
}

export function weeksPart(weeksAndTeachers: string): string {
  const idx: number = weeksAndTeachers.indexOf('[讲授]');
  const head: string = idx >= 0 ? weeksAndTeachers.substring(0, idx) : weeksAndTeachers;
  return head;
}

export function teacherPart(weeksAndTeachers: string): string {
  const slash: number = weeksAndTeachers.indexOf('/');
  if (slash < 0) {
    return '';
  }
  let rest: string = weeksAndTeachers.substring(slash + 1);
  const semicolon: number = rest.indexOf(';');
  if (semicolon >= 0) {
    rest = rest.substring(0, semicolon);
  }
  const bracket: number = rest.indexOf('[主讲]');
  if (bracket >= 0) {
    rest = rest.substring(0, bracket);
  }
  return rest.trim();
}

/** 按 ';' 拆分为非空段（逐段 trim） */
export function splitSegments(text: string): string[] {
  const parts: string[] = text.split(';');
  const list: string[] = [];
  for (const part of parts) {
    const trimmed: string = part.trim();
    if (trimmed.length > 0) {
      list.push(trimmed);
    }
  }
  return list;
}

/** 段内周次文本：截到 '[讲授]' 前；无 '[讲授]' 时截到 '/' 前 */
export function segmentWeeksText(segment: string): string {
  const idx: number = segment.indexOf('[讲授]');
  const head: string = idx >= 0 ? segment.substring(0, idx) : segment;
  const slash: number = head.indexOf('/');
  const weeks: string = slash >= 0 ? head.substring(0, slash) : head;
  return weeks.trim();
}

/** 段内教师：'/' 后内容去掉全部 '[主讲]' 标记（支持一段多师） */
export function segmentTeacher(segment: string): string {
  const slash: number = segment.indexOf('/');
  if (slash < 0) {
    return '';
  }
  return segment.substring(slash + 1).split('[主讲]').join('').trim();
}

/**
 * 解析周次文本为周位图（第 i 位为 '1' 表示第 i 周有课）。
 * 支持 "1-4周,7-9周"、"2-4周(双)"、"18周" 与单/双周后缀；无法解析返回 null。
 */
export function parseWeeksBitmap(weeksText: string): string | null {
  const normalized: string = weeksText.split('，').join(',').trim();
  if (normalized.length === 0) {
    return null;
  }
  const weeks: Set<number> = new Set<number>();
  const tokens: string[] = normalized.split(',');
  for (const rawToken of tokens) {
    const token: string = rawToken.trim();
    if (token.length === 0) {
      continue;
    }
    let body: string = token;
    let parity: number = 0; // 0 不限，1 单周，2 双周
    if (body.endsWith('(双)') || body.endsWith('（双）')) {
      parity = 2;
      body = body.substring(0, body.length - 3);
    } else if (body.endsWith('(单)') || body.endsWith('（单）')) {
      parity = 1;
      body = body.substring(0, body.length - 3);
    }
    if (!body.endsWith('周')) {
      return null;
    }
    body = body.substring(0, body.length - 1);
    const dash: number = body.indexOf('-');
    let startW: number;
    let endW: number;
    if (dash >= 0) {
      startW = Number(body.substring(0, dash));
      endW = Number(body.substring(dash + 1));
    } else {
      startW = Number(body);
      endW = startW;
    }
    if (!Number.isInteger(startW) || !Number.isInteger(endW)) {
      return null;
    }
    if (startW < 1 || endW < startW || endW > 60) {
      return null;
    }
    for (let w: number = startW; w <= endW; w++) {
      if (parity === 1 && w % 2 !== 1) {
        continue;
      }
      if (parity === 2 && w % 2 !== 0) {
        continue;
      }
      weeks.add(w);
    }
  }
  if (weeks.size === 0) {
    return null;
  }
  let maxW: number = 0;
  for (const w of weeks) {
    if (w > maxW) {
      maxW = w;
    }
  }
  let bitmap: string = '';
  for (let w: number = 1; w <= maxW; w++) {
    bitmap += weeks.has(w) ? '1' : '0';
  }
  return bitmap;
}

/** 多段位图按位求并集（长度取最长段） */
export function unionBitmaps(bitmaps: string[]): string {
  let len: number = 0;
  for (const b of bitmaps) {
    if (b.length > len) {
      len = b.length;
    }
  }
  let result: string = '';
  for (let i: number = 0; i < len; i++) {
    let hit: boolean = false;
    for (const b of bitmaps) {
      if (i < b.length && b.charAt(i) === '1') {
        hit = true;
        break;
      }
    }
    result += hit ? '1' : '0';
  }
  return result;
}
