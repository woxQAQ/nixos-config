{ lib, monitoringLib }:
let
  inherit (monitoringLib) datasources;

  grid = x: y: w: h: {
    inherit
      x
      y
      w
      h
      ;
  };

  mkPanel =
    {
      unit ? null,
      ...
    }@attrs:
    lib.recursiveUpdate (
      {
        options = { };
      }
      // lib.optionalAttrs (unit != null) {
        fieldConfig.defaults = { inherit unit; };
      }
    ) (removeAttrs attrs [ "unit" ]);

  mkTarget =
    attrs:
    {
      refId = "A";
      legendFormat = "__auto";
    }
    // attrs;

  target =
    refId: expr: legendFormat:
    mkTarget {
      inherit refId expr legendFormat;
    };

  stackedBarCustom =
    {
      axisLabel,
      fillOpacity ? 70,
    }:
    {
      drawStyle = "bars";
      inherit fillOpacity axisLabel;
      lineWidth = 0;
      showPoints = "never";
      spanNulls = false;
      stacking = {
        mode = "normal";
        group = "A";
      };
      scaleDistribution.type = "linear";
      barAlignment = -1;
      barWidthFactor = 0.85;
    };

  lineCustom =
    { axisLabel }:
    {
      drawStyle = "line";
      fillOpacity = 0;
      lineWidth = 2;
      showPoints = "auto";
      pointSize = 3;
      spanNulls = false;
      stacking = {
        mode = "none";
        group = "A";
      };
      scaleDistribution.type = "linear";
      barAlignment = -1;
      barWidthFactor = 0.85;
      inherit axisLabel;
    };

  timeseriesOptions =
    {
      calcs ? [ "sum" ],
      extraLegend ? { },
    }:
    {
      tooltip = {
        mode = "multi";
        sort = "desc";
      };
      legend = {
        showLegend = true;
        displayMode = "table";
        placement = "bottom";
        inherit calcs;
      }
      // extraLegend;
    };

  piechartOptions = {
    pieType = "donut";
    sort = "desc";
    reduceOptions = {
      calcs = [ "lastNotNull" ];
      values = false;
    };
    legend = {
      showLegend = true;
      displayMode = "table";
      placement = "right";
      values = [
        "value"
        "percent"
      ];
    };
    tooltip.mode = "single";
  };

  statOptions = {
    colorMode = "value";
    graphMode = "none";
    justifyMode = "center";
    reduceOptions.calcs = [ "lastNotNull" ];
  };

  tableOptions = sortByName: {
    showHeader = true;
    cellHeight = "sm";
    sortBy = [
      {
        displayName = sortByName;
        desc = true;
      }
    ];
  };

  overrideByName = name: properties: {
    matcher = {
      id = "byName";
      options = name;
    };
    inherit properties;
  };
in
{
  inherit
    datasources
    grid
    mkPanel
    mkTarget
    target
    stackedBarCustom
    lineCustom
    timeseriesOptions
    piechartOptions
    statOptions
    tableOptions
    overrideByName
    ;

  mkDashboard =
    attrs:
    {
      schemaVersion = 39;
      version = 1;
      timezone = "browser";
      refresh = "1m";
    }
    // attrs;

  row = id: title: y: {
    inherit id title;
    type = "row";
    collapsed = false;
    panels = [ ];
    gridPos = grid 0 y 24 1;
  };

  # Hidden datasource variable for VictoriaLogs (provisioned without a fixed UID).
  logsDatasourceVar = {
    name = "logsDatasource";
    type = "datasource";
    query = datasources.logs.type;
    regex = "/^victorialogs$/";
    refresh = 1;
    hide = 2;
  };

  mkBucketVar = intervals: {
    name = "bucket";
    label = "最小统计粒度";
    type = "interval";
    query = lib.concatStringsSep "," intervals;
    auto = true;
    auto_count = 48;
    auto_min = builtins.head intervals;
    current = {
      text = "自动";
      value = "$__auto_interval_bucket";
    };
    options = [
      {
        text = "自动";
        value = "$__auto_interval_bucket";
        selected = true;
      }
    ]
    ++ map (value: {
      text = value;
      inherit value;
      selected = false;
    }) intervals;
  };

  # Multi-select variable over an OTLP dotted label. A plain intermediate label
  # avoids Grafana's legacy label_values parser choking on dotted label names.
  mkLabelVar =
    {
      datasource ? datasources.prometheus,
      metric,
      identity,
    }:
    name: label: sourceLabel: {
      inherit name label datasource;
      type = "query";
      refresh = 2;
      sort = 1;
      multi = true;
      includeAll = true;
      allValue = ".*";
      current = {
        text = "全部";
        value = [ "$__all" ];
      };
      query = {
        query = ''query_result(count by (option) (label_replace(count_over_time({"${metric}",${identity}}[$__range]), "option", "$1", "${sourceLabel}", "(.*)")))'';
        refId = "${name}Variable";
      };
      regex = ''/option="([^"]+)"/'';
    };

  # OTLP DELTA counters/histograms (aggregationTemporality=1) are stored
  # batch-by-batch in VictoriaMetrics; sum_over_time avoids increase() mistaking
  # smaller batches or restarts for counter resets.
  deltaTotal = series: "sum(sum_over_time(${series}[$__range]))";
  deltaByLabel =
    alias: label: series:
    ''sum by (${alias}) (label_replace(sum_over_time(${series}[$__range]), "${alias}", "$1", "${label}", "(.*)"))'';

  # VictoriaTraces returns exemplar frames even with exemplars=0. They carry
  # repeated bucket values and must not participate in totals or charts.
  traceSamplesOnly = {
    id = "filterFrames";
    options.exclude = {
      id = "byName";
      options = "exemplar";
    };
  };

  widthOverride =
    name: width:
    overrideByName name [
      {
        id = "custom.width";
        value = width;
      }
    ];

  colorOverride =
    name: color:
    overrideByName name [
      {
        id = "color";
        value = {
          mode = "fixed";
          fixedColor = color;
        };
      }
    ];

  unitOverride =
    name: unit: decimals:
    overrideByName name [
      {
        id = "unit";
        value = unit;
      }
      {
        id = "decimals";
        value = decimals;
      }
    ];

  renameRefId =
    {
      refId,
      name,
      regex ? ".*",
    }:
    {
      id = "renameByRegex";
      filter = {
        id = "byRefId";
        options = refId;
      };
      options = {
        inherit regex;
        renamePattern = name;
      };
    };

  binaryCalc =
    {
      left,
      op,
      right,
      alias,
      replaceFields ? false,
    }:
    {
      id = "calculateField";
      options = {
        mode = "binary";
        binary = {
          left.matcher = {
            id = "byName";
            options = left;
          };
          operator = op;
          right.matcher = {
            id = "byName";
            options = right;
          };
        };
        inherit alias;
      }
      // lib.optionalAttrs replaceFields { inherit replaceFields; };
    };

  joinByField =
    {
      byField,
      mode ? "outer",
    }:
    {
      id = "joinByField";
      options = {
        inherit byField mode;
      };
    };

  filterFieldsByName = names: {
    id = "filterFieldsByName";
    options.include.names = names;
  };

  organize = options: {
    id = "organize";
    inherit options;
  };

  # Shared panel/stat builder for OTLP analytics dashboards (Magpie, FlClash).
  mkAnalyticsHelpers =
    {
      datasource ? datasources.prometheus,
      defaultSortBy,
      barFillOpacity ? 65,
      barAxisLabel,
      lineAxisLabel ? "调用耗时",
      shortAsLocale ? false,
      percentDecimals ? null,
    }:
    let
      panel =
        id: title: type: unit: gridPos: targets:
        let
          isLine = unit == "s";
        in
        mkPanel {
          inherit
            id
            title
            type
            datasource
            gridPos
            ;
          unit = if shortAsLocale && unit == "short" then "locale" else unit;
          interval = "$bucket";
          fieldConfig.defaults = {
            min = 0;
            color.mode = "palette-classic";
          }
          // lib.optionalAttrs (unit == "short") { decimals = 0; }
          // lib.optionalAttrs (unit == "percentunit") (
            {
              max = 1;
            }
            // lib.optionalAttrs (percentDecimals != null) { decimals = percentDecimals; }
          )
          // lib.optionalAttrs (type == "timeseries") {
            custom =
              if isLine then
                lineCustom { axisLabel = lineAxisLabel; }
              else
                stackedBarCustom {
                  axisLabel = barAxisLabel;
                  fillOpacity = barFillOpacity;
                };
          };
          options =
            if type == "timeseries" then
              timeseriesOptions { calcs = [ (if isLine then "max" else "sum") ]; }
            else if type == "piechart" then
              piechartOptions
            else if type == "table" then
              tableOptions defaultSortBy
            else
              statOptions;
          targets = map (
            query:
            query
            // {
              instant = type != "timeseries";
              range = type == "timeseries";
              format = if type == "table" then "table" else "time_series";
            }
          ) targets;
        };

      stat =
        id: title: x: unit: color: expression:
        lib.recursiveUpdate
          (panel id title "stat" unit (grid x 1 4 4) [ (target "A" expression title) ])
          {
            fieldConfig.defaults.color = {
              mode = "fixed";
              fixedColor = color;
            };
          };
    in
    {
      inherit panel stat;
    };
}
