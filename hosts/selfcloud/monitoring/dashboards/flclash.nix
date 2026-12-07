{
  lib,
  dLib,
  ...
}:
let
  inherit (dLib)
    datasources
    mkDashboard
    mkPanel
    grid
    row
    target
    stackedBarCustom
    timeseriesOptions
    logsDatasourceVar
    mkBucketVar
    mkLabelVar
    deltaTotal
    deltaByLabel
    overrideByName
    widthOverride
    unitOverride
    joinByField
    filterFieldsByName
    organize
    mkAnalyticsHelpers
    ;

  logsDatasource = datasources.logs;

  # OTLP ingestion preserves dots in metric and label names.
  identity = ''"service.name"="flclash-collector"'';
  selector = ''${identity},"host.name"=~"$host","proxy.group"=~"$proxy_group","proxy.node"=~"$proxy_node","process.name"=~"$process","rule.type"=~"$rule"'';
  activeSelector = ''${identity},"host.name"=~"$host","proxy.group"=~"$proxy_group"'';

  metric = name: extra: ''{"${name}",${selector}${extra}}'';
  trafficAll = metric "flclash.traffic.bytes" "";
  trafficDown = metric "flclash.traffic.bytes" '',"direction"="download"'';
  trafficUp = metric "flclash.traffic.bytes" '',"direction"="upload"'';
  trafficProxy = metric "flclash.traffic.bytes" '',"proxy.node"!~"DIRECT|REJECT|unknown"'';
  closedConns = metric "flclash.connections.closed" "";
  activeConns = ''{"flclash.connections.active",${activeSelector}}'';

  totalBytes = deltaTotal trafficAll;
  totalDown = "(${deltaTotal trafficDown} or (0 * ${totalBytes}))";
  totalUp = "(${deltaTotal trafficUp} or (0 * ${totalBytes}))";
  totalProxy = "(${deltaTotal trafficProxy} or (0 * ${totalBytes}))";

  logsSelector = ''"service.name":="flclash-collector" AND "host.name":~"''${host:regex}" AND "proxy.group":~"''${proxy_group:regex}" AND "proxy.node":~"''${proxy_node:regex}" AND "process.name":~"''${process:regex}" AND "rule.type":~"''${rule:regex}" AND "destination.host":~"''${domain}"'';

  inherit
    (mkAnalyticsHelpers {
      defaultSortBy = "总流量";
      barFillOpacity = 70;
      barAxisLabel = "时间桶内流量";
      percentDecimals = 1;
    })
    panel
    stat
    ;

  breakdownTable =
    id: title: alias: label: columnTitle: gridPos:
    lib.recursiveUpdate
      (panel id title "table" "bytes" gridPos [
        (target "A" "${deltaByLabel alias label trafficDown} or (0 * ${
          deltaByLabel alias label trafficAll
        })" "下载")
        (target "B" "${deltaByLabel alias label trafficUp} or (0 * ${
          deltaByLabel alias label trafficAll
        })" "上传")
        (target "C" "${deltaByLabel alias label trafficAll} > 0" "总流量")
        (target "D" (deltaByLabel alias label closedConns) "连接数")
      ])
      {
        transformations = [
          (joinByField {
            byField = alias;
            mode = "outerTabular";
          })
          (filterFieldsByName [
            alias
            "Value #A"
            "Value #B"
            "Value #C"
            "Value #D"
          ])
          (organize {
            indexByName = {
              ${alias} = 0;
              "Value #C" = 1;
              "Value #A" = 2;
              "Value #B" = 3;
              "Value #D" = 4;
            };
            renameByName = {
              ${alias} = columnTitle;
              "Value #A" = "下载";
              "Value #B" = "上传";
              "Value #C" = "总流量";
              "Value #D" = "连接数";
            };
          })
        ];
        fieldConfig.overrides = [
          (unitOverride "连接数" "locale" 0)
        ];
      };

  logsTable =
    {
      id,
      title,
      description,
      gridPos,
      expr,
      columns,
      widthOverrides ? [ ],
    }:
    let
      fieldNames = map (c: c.field) columns;
      indexByName = lib.listToAttrs (
        lib.imap0 (idx: col: {
          name = col.field;
          value = idx;
        }) columns
      );
      renameByName = lib.listToAttrs (
        map (col: {
          name = col.field;
          value = col.label;
        }) columns
      );
    in
    mkPanel {
      inherit
        id
        title
        description
        gridPos
        ;
      type = "table";
      datasource = logsDatasource;
      unit = "bytes";
      fieldConfig = {
        defaults = {
          min = 0;
          custom.filterable = true;
        };
        overrides = widthOverrides ++ [
          (overrideByName "总流量" [
            {
              id = "custom.width";
              value = 150;
            }
            {
              id = "custom.cellOptions";
              value = {
                type = "gauge";
                mode = "gradient";
                valueDisplayMode = "text";
              };
            }
            {
              id = "color";
              value = {
                mode = "continuous-BlPu";
              };
            }
          ])
          (overrideByName "连接数" [
            {
              id = "unit";
              value = "locale";
            }
            {
              id = "decimals";
              value = 0;
            }
            {
              id = "custom.width";
              value = 90;
            }
          ])
        ];
      };
      options = {
        showHeader = true;
        cellHeight = "sm";
        footer = {
          show = true;
          countRows = false;
          reducer = [ "sum" ];
        };
        sortBy = [
          {
            displayName = "总流量";
            desc = true;
          }
        ];
      };
      targets = [
        {
          refId = "A";
          datasource = logsDatasource;
          queryType = "instant";
          inherit expr;
        }
      ];
      transformations = [
        {
          id = "extractFields";
          options = {
            source = "labels";
            format = "json";
            replace = true;
            keepTime = false;
          };
        }
        {
          id = "convertFieldType";
          options = {
            conversions =
              map
                (targetField: {
                  inherit targetField;
                  destinationType = "number";
                })
                [
                  "total_bytes"
                  "download_bytes"
                  "upload_bytes"
                  "connections"
                ];
            fields = { };
          };
        }
        (filterFieldsByName fieldNames)
        (organize {
          inherit indexByName renameByName;
        })
      ];
    };

  variable = mkLabelVar {
    metric = "flclash.traffic.bytes";
    inherit identity;
  };
in
mkDashboard {
  uid = "selfcloud-flclash";
  title = "FlClash · 流量详情";
  description = "基于 FlClash / Mihomo /connections 采集的流量统计与连接详单。指标写入 VictoriaMetrics（DELTA 计数，重启不重复统计），域名与连接明细写入 VictoriaLogs。";
  tags = [
    "selfcloud"
    "flclash"
    "network"
  ];
  graphTooltip = 1;
  time = {
    from = "now-24h";
    to = "now";
  };
  templating.list = [
    (variable "host" "主机" "host.name")
    (variable "proxy_group" "策略组" "proxy.group")
    (variable "proxy_node" "出站节点" "proxy.node")
    (variable "process" "进程" "process.name")
    (variable "rule" "规则类型" "rule.type")
    {
      name = "domain";
      label = "域名过滤";
      type = "textbox";
      query = "";
      current = {
        text = "";
        value = "";
      };
    }
    (mkBucketVar [
      "1m"
      "5m"
      "15m"
      "1h"
      "6h"
      "1d"
    ])
    logsDatasourceVar
  ];
  panels = [
    (row 100 "流量概览" 0)
    (stat 1 "总流量" 0 "bytes" "purple" totalBytes)
    (stat 2 "总下载" 4 "bytes" "blue" totalDown)
    (stat 3 "总上传" 8 "bytes" "green" totalUp)
    (stat 4 "代理占比" 12 "percentunit" "orange" "${totalProxy} / (${totalBytes} > 0)")
    (stat 5 "已关闭连接" 16 "locale" "semi-dark-blue" (deltaTotal closedConns))
    (stat 6 "当前活跃连接" 20 "locale" "teal" "sum(${activeConns})")

    (row 101 "流量趋势" 5)
    (panel 7 "上下行流量趋势" "timeseries" "bytes" (grid 0 6 12 8) [
      (target "A" "sum(sum_over_time(${trafficDown}[$__interval]))" "下载")
      (target "B" "sum(sum_over_time(${trafficUp}[$__interval]))" "上传")
    ])
    (panel 8 "按出站节点流量趋势" "timeseries" "bytes" (grid 12 6 12 8) [
      (target "A"
        ''topk(10, sum by ("proxy.node") (sum_over_time(${trafficAll}[$__interval])))''
        "{{proxy.node}}"
      )
    ])

    (row 102 "维度分布" 14)
    (panel 9 "策略组流量占比" "piechart" "bytes" (grid 0 15 6 8) [
      (target "A"
        ''sum by ("proxy.group") (sum_over_time(${trafficAll}[$__range])) > 0''
        "{{proxy.group}}"
      )
    ])
    (panel 10 "出站节点流量占比" "piechart" "bytes" (grid 6 15 6 8) [
      (target "A"
        ''topk(12, sum by ("proxy.node") (sum_over_time(${trafficAll}[$__range])) > 0)''
        "{{proxy.node}}"
      )
    ])
    (panel 11 "进程流量占比" "piechart" "bytes" (grid 12 15 6 8) [
      (target "A"
        ''topk(12, sum by ("process.name") (sum_over_time(${trafficAll}[$__range])) > 0)''
        "{{process.name}}"
      )
    ])
    (panel 12 "规则类型流量占比" "piechart" "bytes" (grid 18 15 6 8) [
      (target "A"
        ''sum by ("rule.type") (sum_over_time(${trafficAll}[$__range])) > 0''
        "{{rule.type}}"
      )
    ])

    (row 103 "进程与节点明细" 23)
    (breakdownTable 13 "进程流量明细" "process" "process.name" "进程" (grid 0 24 12 9))
    (breakdownTable 14 "出站节点流量明细" "node" "proxy.node" "节点" (grid 12 24 12 9))

    (row 104 "域名流量分析 · VictoriaLogs" 33)
    (logsTable {
      id = 15;
      title = "Top 50 域名流量排行 · VictoriaLogs";
      description = "按目标域名 / IP 汇总的流量排行（支持顶部「域名过滤」正则筛选与表头列筛选）。";
      gridPos = grid 0 34 12 10;
      expr = ''${logsSelector} | copy "destination.host" as domain | stats by (domain) sum(total_bytes) as total_bytes, sum(download_bytes) as download_bytes, sum(upload_bytes) as upload_bytes, count_uniq("conn.id") as connections | filter total_bytes:>0 | sort by (total_bytes) desc | limit 50'';
      columns = [
        {
          field = "domain";
          label = "目标域名 / IP";
        }
        {
          field = "total_bytes";
          label = "总流量";
        }
        {
          field = "download_bytes";
          label = "下载";
        }
        {
          field = "upload_bytes";
          label = "上传";
        }
        {
          field = "connections";
          label = "连接数";
        }
      ];
      widthOverrides = [
        (widthOverride "目标域名 / IP" 260)
      ];
    })
    (mkPanel {
      id = 17;
      title = "按域名流量趋势（Top 10）· VictoriaLogs";
      description = "按时间桶展示 Top 10 目标域名 / IP 的流量变化（可配合顶部「域名过滤」定位特定域名）。";
      type = "timeseries";
      datasource = logsDatasource;
      unit = "bytes";
      interval = "$bucket";
      gridPos = grid 12 34 12 10;
      fieldConfig.defaults = {
        min = 0;
        color.mode = "palette-classic";
        custom = stackedBarCustom {
          axisLabel = "时间桶内流量";
          fillOpacity = 70;
        };
      };
      options = timeseriesOptions {
        extraLegend = {
          sortBy = "Total";
          sortDesc = true;
        };
      };
      targets = [
        {
          refId = "A";
          datasource = logsDatasource;
          queryType = "statsRange";
          step = "$bucket";
          legendFormat = "{{domain}}";
          expr = ''${logsSelector} | copy "destination.host" as domain | stats by (domain) sum(total_bytes) as bytes | filter bytes:>0 | sort by (bytes) desc | limit 10'';
        }
      ];
    })
    (logsTable {
      id = 18;
      title = "按域名流量明细（域名 × 进程 × 节点 × 规则）· VictoriaLogs";
      description = "按「域名 × 进程 × 出站节点 × 命中规则」细分的流量明细（Top 200，可按任意列排序或过滤）。";
      gridPos = grid 0 44 24 11;
      expr = ''${logsSelector} | copy "destination.host" as domain, "process.name" as process, "proxy.node" as proxy_node | format "<rule.type>:<rule.payload>" as rule_desc | format if ("rule.payload":"") "<rule.type>" as rule_desc | stats by (domain, process, proxy_node, rule_desc) sum(total_bytes) as total_bytes, sum(download_bytes) as download_bytes, sum(upload_bytes) as upload_bytes, count_uniq("conn.id") as connections | filter total_bytes:>0 | sort by (total_bytes) desc | limit 200'';
      columns = [
        {
          field = "domain";
          label = "目标域名 / IP";
        }
        {
          field = "process";
          label = "进程";
        }
        {
          field = "proxy_node";
          label = "出站节点";
        }
        {
          field = "rule_desc";
          label = "命中规则";
        }
        {
          field = "total_bytes";
          label = "总流量";
        }
        {
          field = "download_bytes";
          label = "下载";
        }
        {
          field = "upload_bytes";
          label = "上传";
        }
        {
          field = "connections";
          label = "连接数";
        }
      ];
      widthOverrides = [
        (widthOverride "目标域名 / IP" 280)
        (widthOverride "进程" 140)
        (widthOverride "出站节点" 180)
        (widthOverride "命中规则" 190)
      ];
    })

    (row 105 "连接详单 · VictoriaLogs" 55)
    (mkPanel {
      id = 16;
      title = "最近连接详单（最近 200 条）";
      description = "每条记录对应一次连接关闭或长连接检查点。展开单条记录可查看进程完整路径、目标 IP、命中规则详情、完整代理链与耗时。";
      type = "logs";
      datasource = logsDatasource;
      gridPos = grid 0 56 24 10;
      options = {
        showTime = true;
        sortOrder = "Descending";
        enableLogDetails = true;
      };
      targets = [
        {
          refId = "A";
          datasource = logsDatasource;
          queryType = "instant";
          expr = "${logsSelector} | sort by (_time) desc | limit 200";
        }
      ];
    })
  ];
}
