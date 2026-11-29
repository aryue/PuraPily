/** A grid owns its mounted cells. A visible cell starts its whole row, including
 * columns that the horizontal channel gesture has not uncovered yet. */
export class HomeEntranceCell {
  index: () => number;
  start: (delay: number) => void;

  constructor(index: () => number, start: (delay: number) => void) {
    this.index = index;
    this.start = start;
  }
}

export class HomeEntranceRows {
  private cells: Set<HomeEntranceCell> = new Set<HomeEntranceCell>();
  private pending: Set<HomeEntranceCell> = new Set<HomeEntranceCell>();
  private columns: number = 1;
  private nextStart: number = 0;
  private starts: Map<number, number> = new Map<number, number>();
  private timer: number = -1;

  mount(cell: HomeEntranceCell): void {
    this.cells.add(cell);
  }

  unmount(cell: HomeEntranceCell): void {
    this.cells.delete(cell);
    this.pending.delete(cell);
    if (!this.pending.size && this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  request(cell: HomeEntranceCell, columns: number): void {
    if (!this.cells.has(cell)) return;
    if (this.columns !== columns) {
      this.columns = columns;
      this.starts.clear();
      this.nextStart = 0;
    }
    this.pending.add(cell);
    if (this.timer < 0) this.timer = setTimeout(() => this.flush(), 0);
  }

  private flush(): void {
    this.timer = -1;
    if (!this.pending.size) return;
    const rows = new Set<number>();
    this.pending.forEach((cell: HomeEntranceCell) => rows.add(Math.floor(cell.index() / this.columns)));
    this.pending.clear();
    const now = Date.now();
    this.starts.forEach((start: number, row: number) => {
      if (start < now - 450) this.starts.delete(row);
    });
    Array.from(rows).sort((a: number, b: number) => a - b).forEach((row: number) => {
      if (this.starts.has(row)) return;
      const start = Math.min(now + 108, Math.max(now, this.nextStart));
      this.starts.set(row, start);
      this.nextStart = start + 36;
    });
    this.cells.forEach((cell: HomeEntranceCell) => {
      const row = Math.floor(cell.index() / this.columns);
      if (rows.has(row)) cell.start(Math.max(0, this.starts.get(row)! - now));
    });
  }
}
