/* 金猪鼻奖投票任务 · 原生活动数据（events/<活动名>.js）
 * 主体为严格 JSON，客户端只解析不执行；时间统一北京时间 04:00 业务日。
 */
window.FG_EVENT_CONFIG = {
  "name": "金猪鼻奖投票任务",
  "template": "link",
  "theme": {
    "page-bg": "#000000",
    "shade": "rgba(0,0,0,0.18)",
    "theme": "#ffd76a",
    "text-light": "#ffe9a8",
    "text-dark": "#8a5e0a",
    "black": "#000000",
    "white": "#ffffff",
    "secondary": "rgba(255,255,255,0.75)",
    "card-bg": "rgba(255,215,106,.72)",
    "card-border": "rgba(255,215,106,.9)"
  },
  "timeline": [
    { "label": "分赛道投票", "start": "2026-11-15", "end": "2026-11-21", "link": "https://v.wjx.cn/vm/eDYNicZ.aspx" },
    { "label": "年度终极地图投票", "start": "2026-11-24", "end": "2026-11-26", "link": "https://v.wjx.cn/vm/asdhWdcZ.aspx" },
    { "label": "颁奖典礼", "start": "2026-11-28", "end": "2026-11-28", "link": "" },
    { "label": "活动结束", "start": "2026-12-07", "end": "2026-12-07", "link": "" }
  ],
  "rewards": {
    "titles": ["2026年FGSteam大奖提名委员会"],
    "coin": 500,
    "stone": 0
  }
};
