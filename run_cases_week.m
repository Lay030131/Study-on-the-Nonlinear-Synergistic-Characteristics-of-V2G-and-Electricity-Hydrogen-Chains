function KPI = run_cases_week(week_id, eta_p2g_override)
% 多周/季节鲁棒性：指定 week_id（1~52），运行四情景并返回 KPI
% 可选：eta_p2g_override 覆盖 P2G 效率

if nargin < 1 || isempty(week_id)
    error('run_cases_week: 需要提供 week_id（例如 2, 20, 40）');
end
if nargin < 2
    eta_p2g_override = [];
end

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 数据与窗口选择
country = 'DE';
year_sel = 2019;
Ttake   = 168;

opsd_all = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);

% week_id 对应的起始行（按 168 小时为一周）
start_idx = (week_id-1)*Ttake + 1;
end_idx   = start_idx + Ttake - 1;

if end_idx > height(opsd_all)
    error('run_cases_week: week_id=%d 超出数据长度（end_idx=%d, height=%d）', week_id, end_idx, height(opsd_all));
end

opsd = opsd_all(start_idx:end_idx, :);

ci = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
if ~isfield(ci,'grid') || numel(ci.grid) < end_idx
    ci.grid = 0.25 * ones(height(opsd_all),1);
end
ci.grid = ci.grid(start_idx:end_idx);

%% 2) 初始价格
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

%% 3) 基础参数
base = struct();
base.opsd = opsd;
ci_raw = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);

% 确保拿到“数值向量”
if isstruct(ci_raw) && isfield(ci_raw,'grid')
    ci_vec = ci_raw.grid(:);
elseif isnumeric(ci_raw)
    ci_vec = ci_raw(:);
else
    ci_vec = 0.25 * ones(height(opsd_all),1);
end

% 兜底长度
if numel(ci_vec) < end_idx
    ci_vec(end_idx) = ci_vec(end); %#ok<AGROW>
end

% 切片到该周
ci_week = ci_vec(start_idx:end_idx);

% 传参：ci.grid 必须是 168×1 数值向量
base.ci = struct('grid', ci_week);


base.eta_ch  = 0.95;
base.eta_dis = 0.95;
base.eta_p2g = 0.70;
base.eta_fc  = 0.50;

if ~isempty(eta_p2g_override)
    fprintf('*** Week %d：使用覆盖的 eta_p2g = %.2f ***\n', week_id, eta_p2g_override);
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

%% 4) 四情景
cases = { ...
    'Case1_None',   false, false;  % 无 V2G，无 H2
    'Case2_V2G',    true,  false;  % 仅 V2G
    'Case3_H2',     false, true;   % 仅 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
    };

if ~exist('results','dir'), mkdir results; end

%% 5) 求解
KPI = table();

for iCase = 1:size(cases,1)
    name   = string(cases{iCase,1});
    eva_on = cases{iCase,2};
    h2_on  = cases{iCase,3};

    params = base;
    if ~eva_on, params.P_eva = 0; end
    if ~h2_on,  params.P_p2g = 0; params.P_fc = 0; end

    fprintf('Week %d -> Running %s ...\n', week_id, name);

    [x_opt, ~] = leader_ga(p0, params);

    prices = struct();
    prices.ks_e = x_opt(1:Ttake);
    prices.ks_h = x_opt(Ttake+1:2*Ttake);
    prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
    prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
    prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
    prices.pc   = x_opt(5*Ttake+1:6*Ttake);

    [ledger, kpis] = follower_dispatch_milp(prices, params);

    mr  = getfield_or(kpis,'max_ramp_grid',NaN);
    exr = getfield_or(kpis,'export_ratio',NaN);
    pk  = getfield_or(kpis,'grid_import_peak',NaN);
    p95 = getfield_or(kpis,'grid_import_p95',NaN);
    p2ge= getfield_or(kpis,'p2g_energy',NaN);
    fce = getfield_or(kpis,'fc_energy',NaN);
    co2 = getfield_or(kpis,'carbon_kg_total',NaN);

    newRow = table( ...
        name, week_id, ...
        kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
        kpis.renew_ratio, kpis.peak_valley_grid, mr, exr, pk, p95, ...
        kpis.soc_esa_range, kpis.soc_eva_range, ...
        kpis.cycle_esa, kpis.cycle_eva, ...
        p2ge, fce, co2, ...
        'VariableNames', {'Case','week_id','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                          'renew_ratio','peak_valley_grid','max_ramp_grid','export_ratio','grid_import_peak','grid_import_p95', ...
                          'soc_esa_range','soc_eva_range','cycle_esa','cycle_eva', ...
                          'p2g_energy','fc_energy','carbon_kg_total'} );

    KPI = [KPI; newRow]; %#ok<AGROW>

    % 保存单情景结果（便于回看时序图）
    save(fullfile('results', sprintf('%s_week%02d.mat', name, week_id)), 'prices', 'ledger', 'kpis', 'params');

    fig = figure('Visible','off','Color','w');
    plot_diagnostics(prices, ledger);
    saveas(fig, fullfile('results', sprintf('%s_week%02d_weekDiag.png', name, week_id)));
    close(fig);
end

%% 6) 保存本周 KPI
fname_csv = fullfile('results', sprintf('KPI_cases_week%02d.csv', week_id));
writetable(KPI, fname_csv);
fprintf('Week %d 的四情景已完成，KPI 保存至 %s\n', week_id, fname_csv);

%% 7) 本周协同增益 Delta
A = KPI.system_cost_total(KPI.Case=="Case1_None");
B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
C = KPI.system_cost_total(KPI.Case=="Case3_H2");
D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

Delta = D - (B + C - A);
fprintf('Week %d 协同增益 Delta = %.2f (负值 = 联用更省钱)\n', week_id, Delta);

end

function v = getfield_or(s, fn, default)
if isstruct(s) && isfield(s,fn)
    v = s.(fn);
else
    v = default;
end
end
