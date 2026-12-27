//   我的预约 /reserve/resvInfo 的 data[]：
//     {resvId, uuid, resvStatus, resvBeginTime, resvEndTime, devName, roomName, labName, classKind}
//   房间 /roomMenu?sysKind=8：data[] = 馆 {id,name,children:[{id,name,spanDay,...}]}
//   房间设备 /roomDevice/devInfo?roomSn=<房间名>：data[] = {devId, devName, labId, labName,
//     roomId, roomName, kindId, kindName, kindProp, spanDay, menuType}
//   自习室 /psgSeatMenu?sysKind=8：三层（馆 → 楼层 → 房间），房间带 totalCount / remainCount
//   开放时间 /seatRoom/openScope?roomId=：data[] = {firstTime:["08:00","22:00"], dayOfWeek:0..6}

export class LibicRoom {
  id: number = 0;
  name: string = '';
  campus: string = '';
  floor: string = '';
  total: number = 0;
  remain: number = 0;
  // space = 学习空间（能直接预约，devId 来自 roomDevice/devInfo）
  // seat  = 自习室（只能看余位；逐座 devId 服务端未开放查询）
  isSpace: boolean = false;
  // 房间编号：/roomDevice/devInfo?roomSn= 只认这个（成龙十楼 1002–1007、未来学习中心 2002–3019、学习空间 105）
  sn: string = '';
}

export class LibicFloor {
  name: string = '';
  rooms: LibicRoom[] = [];
}

export class LibicCampus {
  id: number = 0;
  name: string = '';
  total: number = 0;
  remain: number = 0;
  floors: LibicFloor[] = [];

  roomCount(): number {
    let n: number = 0;
    for (let i: number = 0; i < this.floors.length; i++) {
      n += this.floors[i].rooms.length;
    }
    return n;
  }
}

export class LibicSpace {
  devId: number = 0;
  devName: string = '';
  roomName: string = '';
  kindName: string = '';
  roomSn: string = '';
}

//   devId devName coordinate(百分比 "x,y") devStatus devProp roomId roomName labName
//   openStart openEnd openState kindId kindName kindUrl pointSize textSize resvInfo[]
export class LibicSeat {
  devId: number = 0;
  devName: string = '';
  roomName: string = '';
  labName: string = '';
  kindName: string = '';
  x: number = 0;
  y: number = 0;
  // 0 = 空闲，1 = 已占，2 = 不可选（未开放）
  state: number = 0;
  begin: string = '';
  end: string = '';
  openStart: string = '';
  openEnd: string = '';

  // 绕开 ArkTS 里把数字拼成百分比字符串的重复代码
  posX(): string {
    return this.x.toString() + '%';
  }
  posY(): string {
    return this.y.toString() + '%';
  }
}

export class LibicResv {
  resvId: number = 0;
  uuid: string = '';
  status: number = 0;
  // 服务端自带的文字状态（有的版本给 resvStatusName / statusName），有就直接用
  statusText: string = '';
  // 取消时间：有值 = 这条已被取消（与「时间已过 = 已结束」区分开）
  cancelTime: string = '';
  begin: string = '';
  end: string = '';
  devName: string = '';
  roomName: string = '';
  labName: string = '';
  classKind: string = '';
}

export class LibicReserveParser {
  static asRec(v: Object | undefined | null): Record<string, Object> | null {
    if (v === undefined || v === null) {
      return null;
    }
    if (typeof v !== 'object') {
      return null;
    }
    return v as Record<string, Object>;
  }

  static asArr(v: Object | undefined | null): Object[] | null {
    if (v === undefined || v === null) {
      return null;
    }
    if (Array.isArray(v)) {
      return v as Object[];
    }
    return null;
  }

  static text(rec: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = rec[keys[i]];
      if (v !== undefined && v !== null) {
        const s: string = v.toString();
        if (s.length > 0 && s !== 'null') {
          return s;
        }
      }
    }
    return '';
  }

  static num(rec: Record<string, Object>, keys: string[]): number {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = rec[keys[i]];
      if (v !== undefined && v !== null) {
        const n: number = Number(v.toString());
        if (!Number.isNaN(n)) {
          return n;
        }
      }
    }
    return 0;
  }

  // "08:00" 原样返回；"2026-11-15 08:13:00" 取 "08:13"
  static hhmm(v: string): string {
    if (v.length >= 16 && v.indexOf(':') > 10) {
      return v.substring(11, 16);
    }
    if (v.length >= 5) {
      return v.substring(0, 5);
    }
    return v;
  }

  private static dataOf(raw: string): Object[] | null {
    try {
      const root: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      const d: Object | undefined = root['data'];
      return LibicReserveParser.asArr(d);
    } catch (e) {
      return null;
    }
  }

  // 一层层的树摊平成房间列表。isSpace 决定它们能不能真的下单。
  private static walk(node: Record<string, Object>, campus: string, floor: string,
                      isSpace: boolean, out: LibicRoom[]): void {
    const children: Object[] | null = LibicReserveParser.asArr(node['children']);
    const name: string = LibicReserveParser.text(node, ['name', 'roomName']);
    const level: string = floor.length > 0 ? floor : name;
    if (children === null || children.length === 0) {
      const r: LibicRoom = new LibicRoom();
      r.id = LibicReserveParser.num(node, ['id', 'roomId']);
      r.name = name;
      r.campus = campus;
      r.floor = floor;
      r.total = LibicReserveParser.num(node, ['totalCount', 'total', 'seatNum']);
      r.remain = LibicReserveParser.num(node, ['remainCount', 'remain', 'freeNum']);
      r.isSpace = isSpace;
      if (r.id > 0 && r.name.length > 0) {
        out.push(r);
      }
      return;
    }
    for (let i: number = 0; i < children.length; i++) {
      const c: Record<string, Object> | null = LibicReserveParser.asRec(children[i]);
      if (c === null) {
        continue;
      }
      const cCampus: string = campus.length > 0 ? campus : name;
      LibicReserveParser.walk(c, cCampus, level, isSpace, out);
    }
  }

  static parseRooms(raw: string, isSpace: boolean): LibicRoom[] {
    const out: LibicRoom[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const rec: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (rec !== null) {
        LibicReserveParser.walk(rec, '', '', isSpace, out);
      }
    }
    return out;
  }

  // 校区优先：树的第一层就是校区（狮子山图书馆 / 成龙图书馆 / 狮子山未来学习中心），
  // 第二层楼层，第三层房间。roomMenu 只有两层（校区 → 房间），楼层留空。
  static parseCampus(raw: string, isSpace: boolean): LibicCampus[] {
    const out: LibicCampus[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const root: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (root === null) {
        continue;
      }
      const c: LibicCampus = new LibicCampus();
      c.id = LibicReserveParser.num(root, ['id']);
      c.name = LibicReserveParser.text(root, ['name']);
      c.total = LibicReserveParser.num(root, ['totalCount']);
      c.remain = LibicReserveParser.num(root, ['remainCount']);
      const floors: Object[] | null = LibicReserveParser.asArr(root['children']);
      if (floors !== null) {
        for (let f: number = 0; f < floors.length; f++) {
          const fn: Record<string, Object> | null = LibicReserveParser.asRec(floors[f]);
          if (fn === null) {
            continue;
          }
          const fl: LibicFloor = new LibicFloor();
          fl.name = LibicReserveParser.text(fn, ['name']);
          const rooms: Object[] | null = LibicReserveParser.asArr(fn['children']);
          if (rooms === null || rooms.length === 0) {
            // 只有两层：这一层本身就是房间
            LibicReserveParser.takeRoom(fn, c.name, '', isSpace, fl.rooms);
          } else {
            for (let r: number = 0; r < rooms.length; r++) {
              const rn: Record<string, Object> | null = LibicReserveParser.asRec(rooms[r]);
              if (rn !== null) {
                LibicReserveParser.takeRoom(rn, c.name, fl.name, isSpace, fl.rooms);
              }
            }
          }
          if (fl.rooms.length > 0) {
            c.floors.push(fl);
          }
        }
      }
      if (c.name.length > 0) {
        out.push(c);
      }
    }
    return out;
  }

  private static takeRoom(node: Record<string, Object>, campus: string, floor: string,
                          isSpace: boolean, out: LibicRoom[]): void {
    const r: LibicRoom = new LibicRoom();
    r.id = LibicReserveParser.num(node, ['id', 'roomId']);
    r.name = LibicReserveParser.text(node, ['name', 'roomName']);
    r.campus = campus;
    r.floor = floor;
    r.total = LibicReserveParser.num(node, ['totalCount', 'total']);
    r.remain = LibicReserveParser.num(node, ['remainCount', 'remain']);
    r.isSpace = isSpace;
    r.sn = LibicReserveParser.text(node, ['roomSn', 'sn', 'code']);
    if (r.id > 0 && r.name.length > 0) {
      out.push(r);
    }
  }

  static parseSpaces(raw: string, roomSn: string): LibicSpace[] {
    const out: LibicSpace[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const rec: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (rec === null) {
        continue;
      }
      const s: LibicSpace = new LibicSpace();
      s.devId = LibicReserveParser.num(rec, ['devId', 'id']);
      s.devName = LibicReserveParser.text(rec, ['devName', 'name']);
      s.roomName = LibicReserveParser.text(rec, ['roomName']);
      s.kindName = LibicReserveParser.text(rec, ['kindName']);
      s.roomSn = roomSn;
      if (s.devId > 0) {
        out.push(s);
      }
    }
    return out;
  }

  // 服务端时间给的是毫秒时间戳（1794787200000），这里统一转成 yyyy-MM-dd HH:mm
  static datetime(v: Object | undefined | null): string {
    if (v === undefined || v === null) {
      return '';
    }
    const s: string = v.toString();
    if (s.length < 11) {
      return s;
    }
    const n: number = Number(s);
    if (Number.isNaN(n)) {
      return s;
    }
    const d: Date = new Date(n);
    return LibicReserveParser.pad4(d.getFullYear()) + '-' + LibicReserveParser.pad2(d.getMonth() + 1) +
      '-' + LibicReserveParser.pad2(d.getDate()) + ' ' + LibicReserveParser.pad2(d.getHours()) +
      ':' + LibicReserveParser.pad2(d.getMinutes());
  }

  private static pad2(n: number): string {
    return n < 10 ? ('0' + n.toString()) : n.toString();
  }

  private static pad4(n: number): string {
    return n.toString();
  }

  static parseReservations(raw: string): LibicResv[] {
    const out: LibicResv[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const rec: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (rec === null) {
        continue;
      }
      const r: LibicResv = new LibicResv();
      r.uuid = LibicReserveParser.text(rec, ['uuid']);
      r.resvId = LibicReserveParser.num(rec, ['resvId', 'id']);
      r.status = LibicReserveParser.num(rec, ['resvStatus', 'status']);
      r.statusText = LibicReserveParser.text(rec, ['resvStatusName', 'statusName', 'resvStatusText', 'stateName']);
      r.cancelTime = LibicReserveParser.text(rec, ['cancelTime', 'resvCancelTime', 'cancelDate']);
      r.begin = LibicReserveParser.datetime(rec['resvBeginTime'] !== undefined ? rec['resvBeginTime'] : rec['beginTime']);
      r.end = LibicReserveParser.datetime(rec['resvEndTime'] !== undefined ? rec['resvEndTime'] : rec['endTime']);
      // 顶层的 devName/roomName 常是 null，真正的座位信息在 resvDevInfoList[0]
      r.devName = LibicReserveParser.text(rec, ['devName']);
      r.roomName = LibicReserveParser.text(rec, ['roomName']);
      r.labName = LibicReserveParser.text(rec, ['labName']);
      const devs: Object[] | null = LibicReserveParser.asArr(rec['resvDevInfoList']);
      if (devs !== null && devs.length > 0) {
        const dv: Record<string, Object> | null = LibicReserveParser.asRec(devs[0]);
        if (dv !== null) {
          r.devName = LibicReserveParser.text(dv, ['devName']);
          r.roomName = LibicReserveParser.text(dv, ['roomName']);
          r.labName = LibicReserveParser.text(dv, ['labName']);
        }
      }
      r.classKind = LibicReserveParser.text(rec, ['classKind']);
      if (r.resvId > 0 || r.begin.length > 0) {
        out.push(r);
      }
    }
    return out;
  }

  // openScope → 一周每天的开馆区间文本，例如 "08:00–22:00"
  // 逐座座位：GET /ic-web/reserve?resvDates=yyyyMMdd&sysKind=8&roomIds=<房间 id>
  // coordinate 是百分比坐标「15.507412,69.327252」，直接拿来定位座位点位。
  // 四种状态与官网 seat-item 的 handleItemCurrentClass / getCurentTimeStatus 保持一致：
  //   openState=0 或没有 openTimes → 不开放(2)
  //   resvInfo 为空               → 空闲(0)
  //   有任何一条 resvStatus & 2048 → 半空闲(3)   （部分时段被约，仍可补空档）
  //   否则（有预约）              → 使用中(1)
  static parseSeats(raw: string): LibicSeat[] {
    const out: LibicSeat[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const rec: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (rec === null) {
        continue;
      }
      const s: LibicSeat = new LibicSeat();
      s.devId = LibicReserveParser.num(rec, ['devId']);
      s.devName = LibicReserveParser.text(rec, ['devName']);
      s.roomName = LibicReserveParser.text(rec, ['roomName']);
      s.labName = LibicReserveParser.text(rec, ['labName']);
      s.kindName = LibicReserveParser.text(rec, ['kindName']);
      s.openStart = LibicReserveParser.text(rec, ['openStart']);
      s.openEnd = LibicReserveParser.text(rec, ['openEnd']);
      const xy: string = LibicReserveParser.text(rec, ['coordinate']);
      const comma: number = xy.indexOf(',');
      if (comma > 0) {
        const px: number = Number(xy.substring(0, comma));
        const py: number = Number(xy.substring(comma + 1));
        s.x = Number.isNaN(px) ? 0 : px;
        s.y = Number.isNaN(py) ? 0 : py;
      }
      const infos: Object[] | null = LibicReserveParser.asArr(rec['resvInfo']);
      const openState: number = LibicReserveParser.num(rec, ['openState']);
      const hasOpenTimes: boolean = LibicReserveParser.asArr(rec['openTimes']) !== null;
      if (openState === 0 || !hasOpenTimes) {
        s.state = 2;
      } else if (infos !== null && infos.length > 0) {
        const head: Record<string, Object> | null = LibicReserveParser.asRec(infos[0]);
        if (head !== null) {
          s.begin = LibicReserveParser.text(head, ['startTime']);
          s.end = LibicReserveParser.text(head, ['endTime']);
        }
        // 官网 handleItemClass：预约没盖住整个开馆时段 = 半空闲（还有空档可约），
        // 整段都被约走 = 使用中。resvStatus 的 2048 位也是半空闲标记。
        let half: boolean = false;
        let fullCover: boolean = false;
        const openBegin: string = LibicReserveParser.hhmm(LibicReserveParser.text(rec, ['openStart']));
        const openClose: string = LibicReserveParser.hhmm(LibicReserveParser.text(rec, ['openEnd']));
        for (let k: number = 0; k < infos.length; k++) {
          const item: Record<string, Object> | null = LibicReserveParser.asRec(infos[k]);
          if (item === null) {
            continue;
          }
          const st: number = LibicReserveParser.num(item, ['resvStatus']);
          if ((st & 2048) > 0) {
            half = true;
          }
          const b: string = LibicReserveParser.hhmm(LibicReserveParser.text(item, ['startTime']));
          const e: string = LibicReserveParser.hhmm(LibicReserveParser.text(item, ['endTime']));
          if (openBegin.length > 0 && openClose.length > 0 && b.length > 0 && e.length > 0) {
            if (b <= openBegin && e >= openClose) {
              fullCover = true;
            } else {
              half = true;
            }
          }
        }
        s.state = (fullCover && !half) ? 1 : 3;
      } else {
        s.state = 0;
      }
      if (s.devId > 0) {
        out.push(s);
      }
    }
    return out;
  }

  // 空位统计，页面上「共 N 个 / 空闲 M」都从这份数据来，不再另外猜
  static freeCount(list: LibicSeat[]): number {
    let n: number = 0;
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].state === 0) {
        n++;
      }
    }
    return n;
  }

  static parseOpenScope(raw: string): string[] {
    const out: string[] = [];
    const data: Object[] | null = LibicReserveParser.dataOf(raw);
    if (data === null) {
      return out;
    }
    for (let i: number = 0; i < data.length; i++) {
      const rec: Record<string, Object> | null = LibicReserveParser.asRec(data[i]);
      if (rec === null) {
        continue;
      }
      const ft: Object[] | null = LibicReserveParser.asArr(rec['firstTime']);
      if (ft === null || ft.length < 2) {
        continue;
      }
      const s: string = ft[0].toString() + '–' + ft[1].toString();
      out.push(s);
    }
    return out;
  }
}
