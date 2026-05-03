function scan_carbon_price()
% 扫描碳成本权重 beta_carbon 对 V2G+氢能协同增益的影响
% 在每个 beta 下，跑四个情景 Case1_None / Case2_V2G / Case3_H2 / Case4_V2G_H2
% 然后计算 Δ = D - (B + C - A)，画出 Δ–beta 曲线。

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 读取 OPSD 与碳强度数据（和之前脚本一致）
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

% 初始价格（GA 初值）
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

% 基础设备参数（和之前 scan_ev_h2_2d 类似）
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

% 四种技术情景
cases = { ...
    'Case1_None',   false, false;  % 无 V2G，无 H2
    'Case2_V2G',    true,  false;  % 仅 V2G
    'Case3_H2',     false, true;   % 仅 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
    };

if ~exist('results','dir'), mkdir results; end

%% 2) 碳价权重 beta_carbon 扫描列表
beta_list = [0, 0.5, 1.0, 1.5, 2.0, 3.0];   % 0 = 无碳价，>1 = 高碳价
nB = numel(beta_list);

RESULTS = table();
Delta_vec = zeros(nB,1);

%% 3) 对每个 beta 跑四情景并计算 Δ
for ib = 1:nB
    beta = beta_list(ib);
    fprintf('\n===== 扫描 beta_carbon = %.2f =====\n', beta);

    KPI = table();

    for iCase = 1:size(cases,1)
        name   = string(cases{iCase,1});
        eva_on = cases{iCase,2};
        h2_on  = cases{iCase,3};

        % 拷贝基础参数
        params = base;
        params.beta_carbon = beta;   % <<<<<< 关键：设置碳成本权重

        % 基准容量：这里先固定 α_EV = α_H2 = 1
        % 只根据情景开关技术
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

        % 记录一行 KPI
        newRow = table( ...
            name, ...
            kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
            kpis.renew_ratio, kpis.peak_valley_grid, ...
            kpis.soc_esa_range, kpis.soc_eva_range, ...
            kpis.cycle_esa, kpis.cycle_eva, ...
            beta, ...
            'VariableNames', {'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                              'renew_ratio','peak_valley_grid', ...
                              'soc_esa_range','soc_eva_range', ...
                              'cycle_esa','cycle_eva', ...
                              'beta_carbon'});

        KPI = [KPI; newRow]; %#ok<AGROW>

        % 可选：保存完整结果，方便之后调度曲线分析
        save(fullfile('results', ...
            sprintf('%s_beta%.2f.mat', name, beta)), ...
            'prices','ledger','kpis','params');
    end

    % 计算当前 beta 下的协同增益 Δ
    A = KPI.system_cost_total(KPI.Case=="Case1_None");
    B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
    C = KPI.system_cost_total(KPI.Case=="Case3_H2");
    D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

    Delta = D - (B + C - A);
    Delta_vec(ib) = Delta;
    KPI.Delta = Delta * ones(height(KPI),1);

    fprintf('  >>> beta_carbon = %.2f 时 Δ = %.3f (负值 = 协同)\n', beta, Delta);

    RESULTS = [RESULTS; KPI]; %#ok<AGROW>
end

%% 4) 导出结果 CSV
writetable(RESULTS, 'results/scan_carbon_price.csv');
disp('部分结果预览：');
disp(RESULTS(1:min(12,height(RESULTS)), :));

%% 5) 画 Δ–beta 曲线
figure('Color','w');
plot(beta_list, Delta_vec, '-o','LineWidth',1.5);
grid on;
xlabel('\beta_{carbon} （碳成本权重/碳价倍数）');
ylabel('\Delta = D - (B + C - A)');
title('V2G + 氢能 协同增益随碳价权重变化');
end
