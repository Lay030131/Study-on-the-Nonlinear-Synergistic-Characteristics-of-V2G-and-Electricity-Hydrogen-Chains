function KPI = run_cases(eta_p2g_override)
% 运行四种情景（None / V2G / H2 / V2G+H2），并返回 KPI 表
% 如果提供 eta_p2g_override，则用该值覆盖默认的 P2G 效率
%
% 用法：
%   run_cases();             % 使用默认 eta_p2g = 0.70
%   KPI = run_cases(0.65);   % 使用 eta_p2g = 0.65

if nargin < 1
    eta_p2g_override = [];   % 不覆盖，走默认值
end

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 读取 OPSD 与碳强度数据
country = 'DE';
year_sel = 2019;
Ttake   = 168;

opsd = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
opsd = opsd(1:Ttake,:);

ci = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
if ~isfield(ci,'grid') || numel(ci.grid) < Ttake
    ci.grid = 0.25 * ones(Ttake,1);
end
ci.grid = ci.grid(1:Ttake);

%% 2) 初始价格（GA 初值）
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

%% 3) 基础参数
base = struct();
base.opsd = opsd;
base.ci   = ci;

base.eta_ch  = 0.95;
base.eta_dis = 0.95;
base.eta_p2g = 0.70;   % 默认 P2G 效率
base.eta_fc  = 0.50;

% 若外部传入覆盖值，则覆盖默认 eta_p2g
if ~isempty(eta_p2g_override)
    fprintf('*** 使用覆盖的 eta_p2g = %.2f ***\n', eta_p2g_override);
    base.eta_p2g = eta_p2g_override;
end

base.E_esa    = 2000.0;
base.P_esa    = 1000.0;
base.SOC0_esa = 0.5;

base.E_eva    = 2000.0;
base.P_eva    = 1000.0;
base.SOC0_eva = 0.5;
base.deg_cost_eva = 0.02;

base.P_p2g = 800;
base.P_fc  = 800;

base.beta_carbon = 1.0;

%% 4) 四种技术情景
cases = { ...
    'Case1_None',   false, false;  % 无 V2G，无 H2
    'Case2_V2G',    true,  false;  % 仅 V2G
    'Case3_H2',     false, true;   % 仅 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
    };

if ~exist('results','dir'), mkdir results; end

%% 5) 逐情景求解并记录 KPI
KPI = table();

for iCase = 1:size(cases,1)
    name   = string(cases{iCase,1});
    eva_on = cases{iCase,2};
    h2_on  = cases{iCase,3};

    params = base;
    if ~eva_on
        params.P_eva = 0;
    end
    if ~h2_on
        params.P_p2g = 0;
        params.P_fc  = 0;
    end

    fprintf('\n===== Running %s =====\n', name);

    % 上层 GA
    [x_opt, ~] = leader_ga(p0, params);

    % 还原价格向量
    prices = struct();
    prices.ks_e = x_opt(1:Ttake);
    prices.ks_h = x_opt(Ttake+1:2*Ttake);
    prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
    prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
    prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
    prices.pc   = x_opt(5*Ttake+1:6*Ttake);

    % 下层 MILP 出清
    [ledger, kpis] = follower_dispatch_milp(prices, params);

    % 解释型 KPI（若 follower 还没加这些字段，就自动填 NaN）
    mr  = getfield_or(kpis,'max_ramp_grid',NaN);
    exr = getfield_or(kpis,'export_ratio',NaN);
    pk  = getfield_or(kpis,'grid_import_peak',NaN);
    p95 = getfield_or(kpis,'grid_import_p95',NaN);
    p2ge= getfield_or(kpis,'p2g_energy',NaN);
    fce = getfield_or(kpis,'fc_energy',NaN);
    co2 = getfield_or(kpis,'carbon_kg_total',NaN);

    newRow = table( ...
        name, ...
        kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
        kpis.renew_ratio, kpis.peak_valley_grid, mr, exr, pk, p95, ...
        kpis.soc_esa_range, kpis.soc_eva_range, ...
        kpis.cycle_esa, kpis.cycle_eva, ...
        p2ge, fce, co2, ...
        'VariableNames', {'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                          'renew_ratio','peak_valley_grid','max_ramp_grid','export_ratio','grid_import_peak','grid_import_p95', ...
                          'soc_esa_range','soc_eva_range','cycle_esa','cycle_eva', ...
                          'p2g_energy','fc_energy','carbon_kg_total'} );

    KPI = [KPI; newRow]; %#ok<AGROW>

    % 保存单情景结果（含 params，便于复现实验）
    save(fullfile('results', sprintf('%s.mat', name)), 'prices', 'ledger', 'kpis', 'params');

    % 自动生成典型周诊断图（每个情景一张）
    fig = figure('Visible','off','Color','w');
    plot_diagnostics(prices, ledger);
    saveas(fig, fullfile('results', sprintf('%s_weekDiag.png', name)));
    close(fig);
end

%% 6) 输出与保存
disp(KPI);
writetable(KPI, 'results/KPI_cases.csv');
disp('四情景已完成，KPI 保存至 results/KPI_cases.csv');

%% 7) 协同增益 Delta
A = KPI.system_cost_total(KPI.Case=="Case1_None");
B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
C = KPI.system_cost_total(KPI.Case=="Case3_H2");
D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

Delta = D - (B + C - A);
fprintf('协同增益 Delta = %.2f (负值表示 V2G+H2 联用比叠加单独使用更省钱)\n', Delta);

end

function v = getfield_or(s, fn, default)
if isstruct(s) && isfield(s,fn)
    v = s.(fn);
else
    v = default;
end
end
