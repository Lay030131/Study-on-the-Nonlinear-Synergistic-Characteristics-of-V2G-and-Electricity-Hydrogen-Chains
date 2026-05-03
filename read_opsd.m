function opsd = read_opsd(csv_path, country, year_sel)
% Robust reader for OPSD time_series_60min_singleindex.csv
% country: 'DE','GB','FR',... 大写

T = readtable(csv_path,'TextType','string');
vn = T.Properties.VariableNames;

%% 1) 时间列（常见：utc_timestamp）
tidx = find(strcmpi(vn,'utc_timestamp') | ...
            contains(vn,'utc','IgnoreCase',true) | ...
            contains(vn,'time','IgnoreCase',true), 1);
assert(~isempty(tidx),'未找到时间列(如 utc_timestamp)。请检查CSV表头。');

try
    tt = datetime(T{:,tidx}, 'InputFormat','yyyy-MM-dd''T''HH:mm:ssXXX','TimeZone','UTC');
catch
    % 有些版本是无时区的 ISO 字符串
    tt = datetime(T{:,tidx}, 'InputFormat','yyyy-MM-dd''T''HH:mm:ss','TimeZone','UTC');
end
tt.TimeZone = 'UTC';

%% 2) 国家前缀
pref = upper(country) + "_";

%% 3) 智能匹配各列
loadCol  = pickCol(vn, pref, ["load_actual","load","total_load"]);
windCol  = pickCol(vn, pref, ["wind_generation_actual","wind_generation","wind"]);
solarCol = pickCol(vn, pref, ["solar_generation_actual","solar_generation","solar"]);
priceCol = pickPriceCol(vn, pref);   % ← 更鲁棒的价格匹配

assert(~isempty(loadCol),  '未找到负荷列；请把前40个列名贴给我。');
assert(~isempty(windCol),  '未找到风电列；请把前40个列名贴给我。');
assert(~isempty(solarCol), '未找到光伏列；请把前40个列名贴给我。');
assert(~isempty(priceCol), '未找到电价列；上方已打印可疑列名，请把它们发我。');

%% 4) 取数 + 电价单位处理（EUR/MWh → EUR/kWh）
opsd = table();
opsd.time  = tt;
opsd.load  = T{:,loadCol};          % MW（小时均值）
opsd.wind  = T{:,windCol};
opsd.solar = T{:,solarCol};

%% === 单位统一：MW → kW（真正进入 kWh 口径） ===
opsd.load  = 1000 * opsd.load;    % kW
opsd.wind  = 1000 * opsd.wind;    % kW
opsd.solar = 1000 * opsd.solar;   % kW


priceRaw   = T{:,priceCol};         % 通常 EUR/MWh
if max(abs(priceRaw),[],'omitnan') > 10
    opsd.price = priceRaw / 1000;   % → EUR/kWh
else
    opsd.price = priceRaw;
end

%% 5) 只保留指定年份
mask = year(opsd.time) == year_sel;
opsd = opsd(mask,:);
opsd.time.TimeZone = 'UTC';
end

% --------- helper: 一般列名匹配 ----------
function col = pickCol(vn, pref, keys)
idx = [];
for k = 1:numel(keys)
    idx = find(startsWith(vn, pref,'IgnoreCase',true) & contains(vn, keys(k),'IgnoreCase',true), 1);
    if ~isempty(idx), break; end
end
if isempty(idx)
    for k = 1:numel(keys)
        idx = find(contains(vn, keys(k),'IgnoreCase',true), 1);
        if ~isempty(idx), break; end
    end
end
if isempty(idx), col = ""; else, col = vn{idx}; end
end

% --------- helper: 专门匹配“日前电价” ----------
function col = pickPriceCol(vn, pref)
% 常见写法示例：
% DE_day_ahead_price_€MWh
% DE_day_ahead_price_eur_per_mwh
% DE_price_day_ahead
% DE_day_ahead_price
cands = startsWith(vn,pref,'IgnoreCase',true) & ...
        (contains(vn,"day",'IgnoreCase',true) & contains(vn,"price",'IgnoreCase',true) ...
        | contains(vn,"day_ahead",'IgnoreCase',true) ...
        | contains(vn,"price_day_ahead",'IgnoreCase',true) ...
        | contains(vn,"dayahead",'IgnoreCase',true));

idx = find(cands, 1);
if isempty(idx)
    % 退一步：不限国家前缀，只要像“day+price”的列都列出来给你看
    cands2 = (contains(vn,"day",'IgnoreCase',true) & contains(vn,"price",'IgnoreCase',true)) ...
           | contains(vn,"day_ahead",'IgnoreCase',true) ...
           | contains(vn,"price_day_ahead",'IgnoreCase',true) ...
           | contains(vn,"dayahead",'IgnoreCase',true);
    poss = vn(cands2);
    if ~isempty(poss)
        fprintf('\n未直接匹配到价格列，疑似的价格列如下，请挑一个最像“%s*price*”：\n', char(pref));
        disp(poss(:));
    end
    col = "";
else
    col = vn{idx};
end
end
