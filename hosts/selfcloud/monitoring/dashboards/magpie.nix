{
  lib,
  dLib,
  ...
}:
let
  inherit (dLib)
    datasources
    mkDashboard
    grid
    row
    target
    mkBucketVar
    mkLabelVar
    deltaTotal
    deltaByLabel
    traceSamplesOnly
    widthOverride
    colorOverride
    unitOverride
    renameRefId
    binaryCalc
    joinByField
    filterFieldsByName
    organize
    mkAnalyticsHelpers
    ;

  traceDatasource = datasources.tempo;

  # OTLP ingestion preserves dots in metric and label names.
  identity = ''"service.name"="magpie","scope.name"="github.com/yetone/magpie"'';
  # Use the datasource formatter so regex values are also escaped as PromQL strings.
  selector = ''${identity},"gen_ai.provider.name"=~"$provider","gen_ai.request.model"=~"$model","magpie.agent"=~"$agent"'';
  metric = name: extra: ''{"${name}",${selector}${extra}}'';

  calls = metric "gen_ai.client.operation.duration_count" "";
  errors = metric "gen_ai.client.operation.duration_count" '',"error.type"!=""'';
  duration = metric "gen_ai.client.operation.duration_sum" "";
  buckets = metric "gen_ai.client.operation.duration_bucket" "";
  tokens = metric "gen_ai.client.token.usage_sum" "";
  input = metric "gen_ai.client.token.usage_sum" '',"gen_ai.token.type"="input"'';
  output = metric "gen_ai.client.token.usage_sum" '',"gen_ai.token.type"="output"'';

  totalCalls = deltaTotal calls;
  totalErrors = "(${deltaTotal errors} or (0 * ${totalCalls}))";
  byModel = deltaByLabel "model" "gen_ai.request.model";
  modelCalls = byModel calls;
  modelErrors = "(${byModel errors} or (0 * ${modelCalls}))";

  # Use the same spans for cache totals and hit rate, including zero cache usage.
  # Parent spans have no usage attributes and do not count toward either total.
  # Raw TraceQL strings preserve the backslashes from Grafana's regex formatter.
  traceSelector = ''{ resource.service.name = "magpie" && span.gen_ai.provider.name =~ `''${provider:regex}` && span.gen_ai.request.model =~ `''${model:regex}` && span.magpie.agent =~ `''${agent:regex}` && span.gen_ai.usage.cache_read.input_tokens >= 0 && span.gen_ai.usage.cache_creation.input_tokens >= 0 && span.gen_ai.usage.input_tokens >= 0 }'';

  traceTarget = refId: attribute: {
    inherit refId;
    datasource = traceDatasource;
    queryType = "traceql";
    metricsQueryType = "range";
    query = "${traceSelector} | sum_over_time(span.gen_ai.usage.${attribute})";
    # Tempo sends step without expanding variables. Omit it so VictoriaTraces
    # chooses the bucket size for the requested time range.
    filters = [ ];
    exemplars = 0;
  };

  # With one grouping label, Tempo names each value field after the model.
  # Reduce these fields to one row per model in the cache tables.
  modelTraceTarget =
    refId: attribute:
    (traceTarget refId attribute)
    // {
      query = "${traceSelector} | sum_over_time(span.gen_ai.usage.${attribute}) by (span.gen_ai.request.model)";
    };

  inherit
    (mkAnalyticsHelpers {
      defaultSortBy = "调用次数";
      barFillOpacity = 65;
      barAxisLabel = "时间桶内数量";
      lineAxisLabel = "调用耗时";
      shortAsLocale = true;
    })
    panel
    stat
    ;

  # Tempo returns non-overlapping buckets. Sum all buckets for each total,
  # then divide the cache-read total by the input total for the hit rate.
  tracePanel =
    id: title: type: unit: gridPos: targets:
    lib.recursiveUpdate
      (removeAttrs (panel id title type unit gridPos [ ]) [ "interval" ])
      {
        datasource = traceDatasource;
        inherit targets;
        description = "按顶部条件筛选已保存的模型调用 Trace。只统计同时带有缓存读写和输入 Token 字段的 span。时间按 span 开始时刻计算，与 Metrics 的批次上报时间可能不同。";
        options.reduceOptions.calcs = [ "sum" ];
        fieldConfig.defaults.noValue = "无数据";
        transformations = [ traceSamplesOnly ];
      };

  # Tempo uses the model as the frame reference, so each cache table uses one
  # query and reduces all its model series without filtering by query reference.
  modelCachePanel =
    id: title: attribute: x:
    lib.recursiveUpdate
      (tracePanel id title "table" "short" (grid x 30 12 8) [
        (modelTraceTarget "A" attribute)
      ])
      {
        options.sortBy = [
          {
            displayName = "Token 数";
            desc = true;
          }
        ];
        transformations = [
          traceSamplesOnly
          {
            id = "reduce";
            options = {
              mode = "seriesToRows";
              reducers = [ "sum" ];
              labelsToFields = false;
            };
          }
          (organize {
            indexByName = {
              Field = 0;
              Total = 1;
            };
            renameByName = {
              Field = "模型";
              Total = "Token 数";
            };
          })
        ];
      };

  variable = mkLabelVar {
    metric = "gen_ai.client.operation.duration_count";
    inherit identity;
  };
in
mkDashboard {
  uid = "selfcloud-magpie";
  title = "Magpie · 模型用量";
  description = "总量、占比和明细按所选时间范围统计。Metrics 按批次上报时间统计，趋势默认使用自动粒度，查询窗口与实际采样步长一致。缓存用量和 Token 趋势来自已保存的 Trace。调用次数可能包含路由重试，输入 Token 包含重复上下文。";
  version = 8;
  tags = [
    "selfcloud"
    "magpie"
    "gen-ai"
  ];
  graphTooltip = 1;
  time = {
    from = "now-7d";
    to = "now";
  };
  # Layout references: Grafana dashboards 25052 (revision 2) and 25255 (revision 10).
  templating.list = [
    (variable "provider" "供应商" "gen_ai.provider.name")
    (variable "model" "模型" "gen_ai.request.model")
    (variable "agent" "Agent" "magpie.agent")
    (mkBucketVar [
      "5m"
      "15m"
      "1h"
      "6h"
      "1d"
    ])
  ];
  panels = [
    (row 100 "用量概览" 0)
    (stat 1 "调用总数" 0 "short" "blue" totalCalls)
    (stat 2 "错误次数" 4 "short" "red" totalErrors)
    (stat 3 "错误率" 8 "percentunit" "orange" "${totalErrors} / (${totalCalls} > 0)")
    (stat 4 "Token 总量" 12 "short" "purple" (deltaTotal tokens))
    (stat 5 "输入 Token" 16 "short" "blue" (deltaTotal input))
    (stat 6 "输出 Token" 20 "short" "green" (deltaTotal output))

    (tracePanel 16 "缓存读取 Token · Trace" "stat" "short" (grid 0 5 8 4) [
      (traceTarget "A" "cache_read.input_tokens")
    ])
    (tracePanel 17 "缓存写入 Token · Trace" "stat" "short" (grid 8 5 8 4) [
      (traceTarget "A" "cache_creation.input_tokens")
    ])
    (lib.recursiveUpdate
      (tracePanel 18 "Token 缓存命中率 · Trace" "stat" "percentunit" (grid 16 5 8 4) [
        (traceTarget "A" "cache_read.input_tokens")
        (traceTarget "B" "input_tokens")
      ])
      {
        description = "先分别汇总同一组 span 的缓存读取和完整输入 Token，再计算缓存读取占输入的比例。完整输入包含缓存读写。输入为零时显示无输入。只统计已保存且带有缓存字段的 Trace。";
        transformations = [
          traceSamplesOnly
          {
            id = "reduce";
            options = {
              mode = "reduceFields";
              reducers = [ "sum" ];
            };
          }
          (renameRefId {
            refId = "A";
            name = "缓存读取";
          })
          (renameRefId {
            refId = "B";
            name = "完整输入";
          })
          {
            id = "concatenate";
            options.frameNameMode = "drop";
          }
          (binaryCalc {
            left = "缓存读取";
            op = "/";
            right = "完整输入";
            alias = "缓存命中率";
            replaceFields = true;
          })
        ];
        fieldConfig.defaults = {
          decimals = 2;
          mappings = [
            {
              type = "special";
              options = {
                match = "nan";
                result.text = "无输入";
              };
            }
          ];
        };
      }
    )

    (row 101 "用量分布" 9)
    (panel 7 "模型 Token 占比" "piechart" "short" (grid 0 10 12 9) [
      (target "A" "${byModel tokens} > 0" "{{model}}")
    ])
    (panel 8 "供应商调用占比" "piechart" "short" (grid 12 10 6 9) [
      (target "A"
        ''sum by ("gen_ai.provider.name") (sum_over_time(${calls}[$__range])) > 0''
        "{{gen_ai.provider.name}}"
      )
    ])
    (panel 9 "Agent 调用占比" "piechart" "short" (grid 18 10 6 9) [
      (target "A" ''sum by ("magpie.agent") (sum_over_time(${calls}[$__range])) > 0''
        "{{magpie.agent}}"
      )
    ])

    (row 102 "模型明细" 19)
    (lib.recursiveUpdate
      (panel 10 "模型调用、Token 与延迟" "table" "short" (grid 0 20 24 10) [
        (target "A" modelCalls "调用次数")
        (target "B" (byModel input) "输入 Token")
        (target "C" (byModel output) "输出 Token")
        (target "D" modelErrors "错误次数")
        (target "E" "${modelErrors} / (${modelCalls} > 0)" "错误率")
        (target "F" "${byModel duration} / (${modelCalls} > 0)" "平均耗时")
      ])
      {
        description = "按所选时间范围和筛选条件统计。空白表示缺少指标。平均耗时包含异常长调用，不代表实际编码时间。";
        transformations = [
          (joinByField {
            byField = "model";
            mode = "outerTabular";
          })
          (filterFieldsByName [
            "model"
            "Value #A"
            "Value #B"
            "Value #C"
            "Value #D"
            "Value #E"
            "Value #F"
          ])
          (organize {
            indexByName = {
              model = 0;
              "Value #A" = 1;
              "Value #B" = 2;
              "Value #C" = 3;
              "Value #D" = 4;
              "Value #E" = 5;
              "Value #F" = 6;
            };
            renameByName = {
              model = "模型";
              "Value #A" = "调用次数";
              "Value #B" = "输入 Token";
              "Value #C" = "输出 Token";
              "Value #D" = "错误次数";
              "Value #E" = "错误率";
              "Value #F" = "平均耗时";
            };
          })
        ];
        fieldConfig.overrides = [
          (widthOverride "模型" 420)
          (unitOverride "错误率" "percentunit" 2)
          (unitOverride "平均耗时" "s" 2)
        ];
      }
    )

    (modelCachePanel 19 "模型缓存读取 Token · Trace" "cache_read.input_tokens" 0)
    (modelCachePanel 20 "模型缓存写入 Token · Trace" "cache_creation.input_tokens" 12)

    (row 103 "调用与 Token 趋势" 38)
    # Grafana may raise the step above the minimum interval on wide ranges.
    # Use that actual step as the DELTA window to avoid gaps or double counting.
    (panel 11 "调用次数 · 按模型" "timeseries" "short" (grid 0 39 12 9) [
      (target "A"
        ''sum by ("gen_ai.request.model") (sum_over_time(${calls}[$__interval]))''
        "{{gen_ai.request.model}}"
      )
    ])
    (lib.recursiveUpdate
      (tracePanel 12 "Token 用量 · Trace · 自动粒度" "timeseries" "short" (grid 12 39 12 9)
        [
          (traceTarget "A" "input_tokens")
          (traceTarget "B" "output_tokens")
          (traceTarget "C" "cache_read.input_tokens")
          (traceTarget "D" "cache_creation.input_tokens")
        ]
      )
      {
        description = "按已保存的模型调用 Trace 统计，使用自动时间粒度。每根柱子堆叠未缓存输入、缓存读取、缓存写入和输出，合计等于完整输入加输出。未缓存输入 = 完整输入 − 缓存读取 − 缓存写入。顶部供应商、模型和 Agent 筛选均生效。";
        fieldConfig.defaults.custom.axisLabel = "时间桶内 Token · 自动粒度";
        transformations = [
          traceSamplesOnly
        ]
        # Grafana normalizes Tempo's empty value-field name to Value.
        # Leave the time field intact so the buckets can be joined.
        ++
          map
            (
              x:
              renameRefId (
                x
                // {
                  regex = "^(?![Tt]ime$).*";
                }
              )
            )
            [
              {
                refId = "A";
                name = "完整输入";
              }
              {
                refId = "B";
                name = "输出";
              }
              {
                refId = "C";
                name = "缓存读取";
              }
              {
                refId = "D";
                name = "缓存写入";
              }
            ]
        ++ [
          (joinByField {
            byField = "time";
            mode = "outer";
          })
          (binaryCalc {
            left = "完整输入";
            op = "-";
            right = "缓存读取";
            alias = "输入减缓存读取";
          })
          (binaryCalc {
            left = "输入减缓存读取";
            op = "-";
            right = "缓存写入";
            alias = "未缓存输入";
          })
          (organize {
            excludeByName = {
              "完整输入" = true;
              "输入减缓存读取" = true;
            };
            indexByName = {
              time = 0;
              "未缓存输入" = 1;
              "缓存读取" = 2;
              "缓存写入" = 3;
              "输出" = 4;
            };
          })
        ];
        fieldConfig.overrides = [
          (colorOverride "未缓存输入" "purple")
          (colorOverride "缓存读取" "blue")
          (colorOverride "缓存写入" "orange")
          (colorOverride "输出" "green")
        ];
      }
    )

    (row 104 "延迟与可靠性" 48)
    (
      (panel 13 "调用耗时" "timeseries" "s" (grid 0 49 12 9) [
        (target "A"
          "sum(sum_over_time(${duration}[$__interval])) / (sum(sum_over_time(${calls}[$__interval])) > 0)"
          "平均"
        )
        (target "B"
          "histogram_quantile(0.50, sum by (le) (sum_over_time(${buckets}[$__interval]))) > 0"
          "P50"
        )
        (target "C"
          "histogram_quantile(0.95, sum by (le) (sum_over_time(${buckets}[$__interval]))) > 0"
          "P95"
        )
      ])
      // {
        description = "每个时间桶分别计算平均耗时和直方图分位数，默认自动粒度。无调用时留空，不连接空档。纵轴使用线性刻度并保留异常长调用；P50 和 P95 在调用量少时误差较大。";
      }
    )
    (panel 14 "错误次数" "timeseries" "short" (grid 12 49 12 9) [
      (target "A"
        ''sum by ("gen_ai.provider.name", "error.type") (sum_over_time(${errors}[$__interval]))''
        "{{gen_ai.provider.name}} · {{error.type}}"
      )
    ])
    (lib.recursiveUpdate
      (panel 15 "错误汇总" "table" "short" (grid 0 58 24 8) [
        (target "A"
          ''sort_desc(sum by ("gen_ai.provider.name", "gen_ai.request.model", "error.type") (sum_over_time(${errors}[$__range])) > 0)''
          "错误次数"
        )
      ])
      {
        description = "按供应商、模型和错误类型统计次数。指标不含每次请求的错误消息。";
        options.sortBy = [
          {
            displayName = "错误次数";
            desc = true;
          }
        ];
        transformations = [
          (organize {
            excludeByName.Time = true;
            indexByName = {
              "gen_ai.provider.name" = 0;
              "gen_ai.request.model" = 1;
              "error.type" = 2;
              Value = 3;
            };
            renameByName = {
              "gen_ai.provider.name" = "供应商";
              "gen_ai.request.model" = "模型";
              "error.type" = "错误类型";
              Value = "错误次数";
            };
          })
        ];
      }
    )
  ];
}
