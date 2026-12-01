import { describe, it, expect } from '@ohos/hypium';
import { CardBinder, CardCellItem, CardCourseData, WeekCellData } from '../main/ets/data/CardBinder';

export default function cardBinderTest() {
  describe('CardBinder', () => {
    it('cell_in_week_bitmap_hit_and_miss', 0, () => {
      const cell: CardCellItem = new CardCellItem();
      cell.w = '101';
      // 位图命中
      expect(CardBinder.cellInWeek(cell, 1)).assertTrue();
      // 位图未命中
      expect(CardBinder.cellInWeek(cell, 2)).assertFalse();
      expect(CardBinder.cellInWeek(cell, 3)).assertTrue();
      // 周次超出位图长度视为不上课
      expect(CardBinder.cellInWeek(cell, 4)).assertFalse();
    });

    it('cell_in_week_empty_bitmap_and_unknown_week', 0, () => {
      const cell: CardCellItem = new CardCellItem();
      cell.w = '';
      // 无位图时无法判断，保守视为有课
      expect(CardBinder.cellInWeek(cell, 1)).assertTrue();
      const known: CardCellItem = new CardCellItem();
      known.w = '1';
      // 有位图但周次未知（<=0）不放行
      expect(CardBinder.cellInWeek(known, 0)).assertFalse();
    });

    it('to_course_data_maps_compact_fields', 0, () => {
      const cell: CardCellItem = new CardCellItem();
      cell.t = '08:00';
      cell.n = '内科学';
      cell.p = '一教';
      const list: CardCourseData[] = CardBinder.toCourseData([cell]);
      expect(list.length).assertEqual(1);
      expect(list[0].time).assertEqual('08:00');
      expect(list[0].name).assertEqual('内科学');
      expect(list[0].place).assertEqual('一教');
    });

    it('to_grid_cells_maps_grid_fields', 0, () => {
      const cell: CardCellItem = new CardCellItem();
      cell.d = 2;
      cell.s = 3;
      cell.e = 4;
      cell.n = '外科学';
      cell.p = '二教';
      cell.r = '1';
      cell.c = '#E8F3DB';
      const grid: WeekCellData[] = CardBinder.toGridCells([cell]);
      expect(grid.length).assertEqual(1);
      expect(grid[0].d).assertEqual(2);
      expect(grid[0].s).assertEqual(3);
      expect(grid[0].e).assertEqual(4);
      expect(grid[0].n).assertEqual('外科学');
      expect(grid[0].p).assertEqual('二教');
      expect(grid[0].r).assertEqual('1');
      expect(grid[0].c).assertEqual('#E8F3DB');
    });
  });
}
