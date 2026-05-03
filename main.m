clear; clc;

% 把 src 及其子目录加入路径
addpath(genpath(fullfile(pwd,'src')));

%% ===== 1) 数据加载 =====
country  = 'DE';     % 国家：DE/GB/FR...
year_sel = 2019;     % 选择年份（与 OPSD 对齐）

% 你的两份原始下载文件
opsd = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
% ev   = read_acn('data/acndata_sessions.json', year_sel);
% 原：ev   = read_acn('data/acndata_sessions.json', year_sel);
try
    ev = read_acn('data/acndata_sessions.json', year_sel);
catch
    warning('ACN JSON 解析失败，先用占位可用率 0.5。建议改用 CSV 导出。');
    ev.time  = opsd.time;
    ev.avail = 0.5 * ones(height(opsd),1);
    ev.in_use = []; ev.cap = [];
end

ci   = read_ci_gb('data/carbon_intensity_gb.csv', year_sel); % 若没有文件，read_ci_gb 会给常数

% —— 只取一个窗口做联调（先跑通后再放大）——
Ttake = 168;                  % 例如一周=168小时
opsd  = opsd(1:Ttake, :);

% 碳强度对齐（若长度不足直接报错或改成常数）
if ~isfield(ci,'grid') || numel(ci.grid) < Ttake
    warning('ci.grid 不足或不存在，临时使用常数 0.25 kg/kWh');
    ci.grid = 0.25 * ones(Ttake,1);
else
    ci.grid = ci.grid(1:Ttake);
end

% EV 可用率对齐（此版本还未使用，可先对齐备用）
if isfield(ev,'avail')
    if numel(ev.avail) < Ttake
        ev.avail(end+1:Ttake,1) = 0;
    else
        ev.avail = ev.avail(1:Ttake);
    end
    ev.time = opsd.time;
else
    ev.avail = 0.5*ones(Ttake,1);
    ev.time  = opsd.time;
end

% —— 初始价格（单位统一按 $/kWh；碳价 $/kgCO2）——
p0 = struct();
p0.ks_e = 0.25*ones(Ttake,1);  p0.rb_e = 0.05*ones(Ttake,1);
p0.ks_h = 0.15*ones(Ttake,1);  p0.rb_h = 0.03*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);  % 内部碳价 $/kgCO2

%% ===== 2) 上层：GA 优化多载体价格 + 碳价 =====
params = struct();
params.opsd = opsd;
params.ev   = ev;
params.ci   = ci;

% === EV/V2G 参数（按需改） ===
params.eva = struct( ...
    'Pmax',   40, ...        % kW（单桩等效或聚合上限）
    'Ecap',   200, ...       % kWh（聚合等效容量）
    'eta_ch', 0.95, ...
    'eta_dis',0.95, ...
    'SOCmin', 0.1, ...
    'SOCmax', 0.9, ...
    'soc0',   0.5, ...       % 初始 SOC（0~1）
    'deg_cost', 5e-4, ...    % $/kWh 退化
    'avail',  ev.avail );    % 0~1，可来自 ACN 或占位

% === 氢能链参数（按需改） ===
params.eoa = struct( ...
    'P_elec_max', 60, ...    % kW
    'P_fc_max',   60, ...
    'H2cap',      300, ...   % kWh-H2
    'h2_0',       50,  ...
    'eta_elec',   0.65, ...
    'eta_fc',     0.55, ...
    'om_elec',    3e-4, ...  % $/kWh
    'om_fc',      5e-4  );


[x_opt, trace, ga_trace] = leader_ga(p0, params);

%% ===== 3) 下层：在最优价格下出清 =====
% GA 返回的是向量，把它拆回结构体给从层
T = height(opsd);
prices.ks_e = x_opt(1:T);
prices.ks_h = x_opt(T+1:2*T);
prices.ks_c = x_opt(2*T+1:3*T);
prices.rb_e = x_opt(3*T+1:4*T);
prices.rb_h = x_opt(4*T+1:5*T);
prices.pc   = x_opt(5*T+1:6*T);

[ledger, kpis] = follower_dispatch_milp_v2(prices, params);

%% ===== 4) 输出 + 收敛曲线 =====
disp(kpis);

% 收敛曲线（直接用 GA Output 结构）
if ~isempty(ga_trace) && isnumeric(ga_trace)
    figure;
    plot(ga_trace, 'b-o', 'LineWidth', 1.5, 'MarkerSize', 4);
    grid on;
    title('Leader GA 收敛曲线', 'FontSize', 12);
    xlabel('GA 迭代代数');
    ylabel('系统总成本');
    subtitle(sprintf('最终成本: %.2f', ga_trace(end)));
end
