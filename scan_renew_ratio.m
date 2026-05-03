function scan_renew_ratio()
% 扫描可再生渗透率 gamma_ren 对 V2G+氢能协同增益的影响
% 在每个 gamma 下，跑四个情景 Case1_None / Case2_V2G / Case3_H2 / Case4_V2G_H2
% 然后计算 Δ = D - (B + C - A)，并输出更丰富的机理型图表。

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 读取 OPSD 与碳强度数据
country = 'DE';
year_sel = 2019;
Ttake   = 168;

opsd_raw = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
opsd_raw = opsd_raw(1:Ttake,:);

ci = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
if ~isfield(ci,'grid') || numel(ci.grid) < Ttake
    ci.grid = 0.25 * ones(Ttake,1);
end
ci.grid = ci.grid(1:Ttake);

% 初始价格（GA 初值）
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

% 基础设备参数（与其他扫描脚本保持一致）
base = struct();
base.ci = ci;          % 直接传 read_ci_gb 返回的结构体（里面已有 .grid 向量）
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

% 碳成本权重：固定为 1（基准碳价）
base.beta_carbon = 1.0;

% 四种技术情景
cases = { ...
    'Case1_None',   false, false;  % 无 V2G，无 H2
    'Case2_V2G',    true,  false;  % 仅 V2G
    'Case3_H2',     false, true;   % 仅 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
    };

if ~exist('results','dir'), mkdir results; end

%% 2) gamma_ren 扫描列表
gamma_list = [0.5, 1.0, 1.5, 2.0];
nG = numel(gamma_list);

RESULTS = table();
Delta_vec = zeros(nG,1);

%% 3) 对每个 gamma 跑四情景并计算 Δ
for ig = 1:nG
    gamma = gamma_list(ig);
    fprintf('\n===== 扫描 gamma_ren = %.2f =====\n', gamma);

    % 根据 gamma 调整可再生出力
    opsd = opsd_raw;

    % >>>>>>> 根据你的实际字段名修改（已做字段自适应） <<<<<<<
    if isfield(opsd,'P_wind'), opsd.P_wind = gamma * opsd.P_wind; end
    if isfield(opsd,'P_pv'),   opsd.P_pv   = gamma * opsd.P_pv;   end
    if isfield(opsd,'wind'),   opsd.wind   = gamma * opsd.wind;   end
    if isfield(opsd,'solar'),  opsd.solar  = gamma * opsd.solar;  end
    % ------------------------------------------------------------

    base.opsd = opsd;

    KPI = table();

    for iCase = 1:size(cases,1)
        name   = string(cases{iCase,1});
        eva_on = cases{iCase,2};
        h2_on  = cases{iCase,3};

        params = base;

        % 固定 α_EV = α_H2 = 1，仅改变可再生渗透率
        if ~eva_on
            params.P_eva = 0;
        end
        if ~h2_on
            params.P_p2g = 0;
            params.P_fc  = 0;
        end

        fprintf('  -> Running %s ...\n', name);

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
        mr   = getfield_or(kpis,'max_ramp_grid',NaN);
        exr  = getfield_or(kpis,'export_ratio',NaN);
        p2ge = getfield_or(kpis,'p2g_energy',NaN);
        fce  = getfield_or(kpis,'fc_energy',NaN);
        co2  = getfield_or(kpis,'carbon_kg_total',NaN);

        % 记录一行 KPI
        newRow = table( ...
            name, ...
            kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
            kpis.renew_ratio, kpis.peak_valley_grid, mr, exr, ...
            kpis.soc_esa_range, kpis.soc_eva_range, ...
            kpis.cycle_esa, kpis.cycle_eva, ...
            p2ge, fce, co2, ...
            gamma, ...
            'VariableNames', {'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                              'renew_ratio','peak_valley_grid','max_ramp_grid','export_ratio', ...
                              'soc_esa_range','soc_eva_range', ...
                              'cycle_esa','cycle_eva', ...
                              'p2g_energy','fc_energy','carbon_kg_total', ...
                              'gamma_ren'} );

        KPI = [KPI; newRow]; %#ok<AGROW>

        % 保存 mat（便于后续回看时序）
        save(fullfile('results', sprintf('%s_gamma%.2f.mat', name, gamma)), ...
            'prices','ledger','kpis','params');
    end

    % 计算当前 gamma 下的协同增益 Δ
    A = KPI.system_cost_total(KPI.Case=="Case1_None");
    B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
    C = KPI.system_cost_total(KPI.Case=="Case3_H2");
    D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

    Delta = D - (B + C - A);
    Delta_vec(ig) = Delta;
    KPI.Delta = Delta * ones(height(KPI),1);

    fprintf('  >>> gamma_ren = %.2f 时 Δ = %.3f (负值 = 协同)\n', gamma, Delta);

    RESULTS = [RESULTS; KPI]; %#ok<AGROW>
end

%% 4) 导出结果 CSV
writetable(RESULTS, 'results/scan_renew_ratio.csv');
disp('部分结果预览：');
disp(RESULTS(1:min(12,height(RESULTS)), :));

%% 5) 画图：Δ–gamma（主图）
figure('Color','w');
plot(gamma_list, Delta_vec, '-o','LineWidth',1.5);
grid on;
xlabel('\gamma_{ren}（可再生渗透率倍数）');
ylabel('\Delta = D - (B + C - A)');
title('V2G + 氢能 协同增益随可再生渗透率变化');

%% 6) 画图：P2G/FC 激活（机理图）
% 取 Case4 的 p2g/fc 能量随 gamma 变化
p2g_e = zeros(nG,1);
fc_e  = zeros(nG,1);
pv    = zeros(nG,1);
ramp  = zeros(nG,1);

for ig = 1:nG
    gamma = gamma_list(ig);
    sub = RESULTS(RESULTS.gamma_ren==gamma & RESULTS.Case=="Case4_V2G_H2", :);
    if ~isempty(sub)
        p2g_e(ig) = sub.p2g_energy(1);
        fc_e(ig)  = sub.fc_energy(1);
        pv(ig)    = sub.peak_valley_grid(1);
        ramp(ig)  = sub.max_ramp_grid(1);
    end
end

figure('Color','w');
plot(gamma_list, p2g_e, '-o','LineWidth',1.5); hold on;
plot(gamma_list, fc_e,  '-o','LineWidth',1.5);
grid on;
xlabel('\gamma_{ren}');
ylabel('Energy proxy (sum over week)');
title('Case4：P2G / FC 使用量随可再生渗透率变化');
legend('P2G energy','FC energy','Location','best');

%% 7) 画图：电网友好性（峰谷差/最大爬坡）
figure('Color','w');
plot(gamma_list, pv,   '-o','LineWidth',1.5); hold on;
plot(gamma_list, ramp, '-o','LineWidth',1.5);
grid on;
xlabel('\gamma_{ren}');
ylabel('Grid metric');
title('Case4：电网友好性指标随可再生渗透率变化');
legend('Peak-Valley','Max Ramp','Location','best');

end

function v = getfield_or(s, fn, default)
if isstruct(s) && isfield(s,fn)
    v = s.(fn);
else
    v = default;
end
end
