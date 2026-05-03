function scan_eva_capacity()
% 扫描 EV 容量倍率 alpha_ev，观察四情景 KPI 和协同增益 Delta 的变化

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 数据与基础参数（与 run_baseline / run_cases 一致）
country = 'DE';
year_sel = 2019;
Ttake   = 168;

% OPSD 负荷/风光/电价
opsd = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
opsd = opsd(1:Ttake,:);

% 碳强度
ci = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
if ~isfield(ci,'grid') || numel(ci.grid)<Ttake
    ci.grid = 0.25*ones(Ttake,1);
end
ci.grid = ci.grid(1:Ttake);

% 上层价格初值
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

% 基础设备参数（作为倍率放大的基准）
base = struct();
base.opsd = opsd;
base.ci   = ci;

base.eta_ch  = 0.95;
base.eta_dis = 0.95;
base.eta_p2g = 0.70;
base.eta_fc  = 0.50;

base.E_esa    = 2000.0;
base.P_esa    = 1000.0;
base.SOC0_esa = 0.5;

base.E_eva    = 2000.0;
base.P_eva    = 1000.0;
base.SOC0_eva = 0.5;
base.deg_cost_eva = 0.02;

base.P_p2g = 800;
base.P_fc  = 800;

% 四个情景：是否开启 V2G / H2
cases = { ...
    'Case1_None',   false, false;  % 无 V2G，无 H2
    'Case2_V2G',    true,  false;  % 仅 V2G
    'Case3_H2',     false, true;   % 仅 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
    };

if ~exist('results','dir'), mkdir results; end

%% 2) 扫描的 EV 容量倍率
alpha_list = [0.5 1.0 1.5 2.0 3.0];

RESULTS = table();  % 汇总所有结果

for ia = 1:numel(alpha_list)
    alpha_ev = alpha_list(ia);
    fprintf('\n===== 扫描 alpha_ev = %.2f =====\n', alpha_ev);

    % 基于 base 放大 EV 容量和功率
    base_alpha        = base;
    base_alpha.E_eva  = alpha_ev * base.E_eva;
    base_alpha.P_eva  = alpha_ev * base.P_eva;

    % 当前 alpha 下的 KPI
    KPI = table();   % 空表，让 MATLAB 自己推断变量类型

    for i = 1:size(cases,1)
        name   = string(cases{i,1});
        eva_on = cases{i,2};
        h2_on  = cases{i,3};

        % 本情景参数
        params = base_alpha;
        if ~eva_on
            % 关闭 V2G：只把功率关掉，容量保留即可避免 1/E_eva 变成 Inf
            params.P_eva = 0;
        end
        if ~h2_on
            % 关闭 H2：功率置零
            params.P_p2g = 0;
            params.P_fc  = 0;
        end

        fprintf('  -> Running %s ...\n', name);

        % 上层 GA 求价格
        [x_opt, ~] = leader_ga(p0, params);

        % 拆回价格结构
        prices = struct();
        prices.ks_e = x_opt(1:Ttake);
        prices.ks_h = x_opt(Ttake+1:2*Ttake);
        prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
        prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
        prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
        prices.pc   = x_opt(5*Ttake+1:6*Ttake);

        % 下层 MILP 出清
        [ledger, kpis] = follower_dispatch_milp(prices, params);

        % 兼容：如果 follower_dispatch_milp 里还没加这些 KPI，就用 NaN 占位
        if isfield(kpis,'renew_ratio'),      rr  = kpis.renew_ratio;      else, rr  = NaN; end
        if isfield(kpis,'peak_valley_grid'), pvg = kpis.peak_valley_grid; else, pvg = NaN; end
        if isfield(kpis,'soc_esa_range'),    seR = kpis.soc_esa_range;    else, seR = NaN; end
        if isfield(kpis,'soc_eva_range'),    svR = kpis.soc_eva_range;    else, svR = NaN; end
        if isfield(kpis,'cycle_esa'),        cyE = kpis.cycle_esa;        else, cyE = NaN; end
        if isfield(kpis,'cycle_eva'),        cyV = kpis.cycle_eva;        else, cyV = NaN; end

        % 构造一行 KPI
        newRow = table( ...
            name, ...
            kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
            rr, pvg, seR, svR, cyE, cyV, ...
            'VariableNames', {'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                              'renew_ratio','peak_valley_grid', ...
                              'soc_esa_range','soc_eva_range', ...
                              'cycle_esa','cycle_eva'});

        KPI = [KPI; newRow]; %#ok<AGROW>

        % 保存单个算例（可选）
        save(fullfile('results', sprintf('%s_alpha%.2f.mat', name, alpha_ev)), ...
             'prices','ledger','kpis','params');
    end

    % 计算当前 alpha 下的协同增益 Delta
    A = KPI.system_cost_total(KPI.Case=="Case1_None");
    B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
    C = KPI.system_cost_total(KPI.Case=="Case3_H2");
    D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

    Delta = D - (B + C - A);
    fprintf('  >>> alpha_ev = %.2f 时协同增益 Delta = %.3f (负值 = 协同)\n', ...
            alpha_ev, Delta);

    % 加上 alpha_ev 与 Delta 两列
    KPI.alpha_ev = alpha_ev * ones(height(KPI),1);
    KPI.Delta    = Delta   * ones(height(KPI),1);

    % 汇总到 RESULTS
    RESULTS = [RESULTS; KPI]; %#ok<AGROW>
end

% 导出结果
writetable(RESULTS,'results/scan_eva_capacity.csv');
disp('所有扫描结果：');
disp(RESULTS);

% 画 Delta 随 alpha_ev 的变化曲线（取每个 alpha 的第一行即可）
alphas = unique(RESULTS.alpha_ev);
Delta_vals = zeros(numel(alphas),1);
for k = 1:numel(alphas)
    idx = find(RESULTS.alpha_ev == alphas(k), 1, 'first');
    Delta_vals(k) = RESULTS.Delta(idx);
end

figure('Color','w');
plot(alphas, Delta_vals, '-o','LineWidth',1.5);
grid on;
xlabel('\alpha_{EV} (EV 容量倍率)');
ylabel('\Delta = D - (B + C - A)');
title('V2G + 氢能 协同增益随 EV 容量倍率变化');

end
