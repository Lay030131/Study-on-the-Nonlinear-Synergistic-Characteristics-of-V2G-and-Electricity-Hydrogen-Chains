function scan_h2_capacity()
% 扫描 H2 链容量倍率 alpha_h2，观察四情景 KPI 和协同增益 Delta 的变化

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 数据 & 初值（和 run_cases 保持一致）
country = 'DE'; 
year_sel = 2019; 
Ttake   = 168;

opsd = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
opsd = opsd(1:Ttake,:);

ci = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
if ~isfield(ci,'grid') || numel(ci.grid)<Ttake
    ci.grid = 0.25*ones(Ttake,1);
end
ci.grid = ci.grid(1:Ttake);

% 价格初值
p0.ks_e = 0.25*ones(Ttake,1); 
p0.ks_h = 0.05*ones(Ttake,1); 
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1); 
p0.rb_h = 0.03*ones(Ttake,1); 
p0.pc   = 0.02*ones(Ttake,1);

% 基础参数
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

% 四个情景
cases = {
    'Case1_None',   false, false;  % 无 V2G，无氢
    'Case2_V2G',    true,  false;  % 只开 V2G
    'Case3_H2',     false, true;   % 只开 H2
    'Case4_V2G_H2', true,  true    % V2G + H2
};

if ~exist('results','dir'), mkdir results; end

%% 2) 扫描的 H2 容量倍率
alpha_list = [0.5 1.0 1.5 2.0 3.0];

RESULTS = table();

for ia = 1:numel(alpha_list)
    alpha_h2 = alpha_list(ia);
    fprintf('\n===== 扫描 alpha_h2 = %.2f =====\n', alpha_h2);

    % 放大 H2 功率容量
    base_alpha        = base;
    base_alpha.P_p2g  = alpha_h2 * base.P_p2g;
    base_alpha.P_fc   = alpha_h2 * base.P_fc;

    % 当前 alpha 下四情景 KPI
    KPI = table('Size',[0 11], ...
        'VariableTypes',{'string','double','double','double','double', ...
                         'double','double','double','double','double','double'}, ...
        'VariableNames',{'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                         'renew_ratio','peak_valley_grid', ...
                         'soc_esa_range','soc_eva_range', ...
                         'cycle_esa','cycle_eva'});

    for i = 1:size(cases,1)
        name   = string(cases{i,1});
        eva_on = cases{i,2};
        h2_on  = cases{i,3};

        params = base_alpha;
        if ~eva_on
            % 关闭 V2G：只把功率关掉
            params.P_eva = 0;
        end
        if ~h2_on
            % 关闭 H2：功率置零
            params.P_p2g = 0; 
            params.P_fc  = 0;
        end

        fprintf('  -> Running %s ...\n', name);
        [x_opt, ~] = leader_ga(p0, params);

        prices = struct();
        prices.ks_e = x_opt(1:Ttake);
        prices.ks_h = x_opt(Ttake+1:2*Ttake);
        prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
        prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
        prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
        prices.pc   = x_opt(5*Ttake+1:6*Ttake);

        [ledger, kpis] = follower_dispatch_milp(prices, params);

        KPI = [KPI; {name, ...
            kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
            kpis.renew_ratio, kpis.peak_valley_grid, ...
            kpis.soc_esa_range, kpis.soc_eva_range, ...
            kpis.cycle_esa, kpis.cycle_eva}];

        save(fullfile('results', ...
            sprintf('%s_h2alpha%.2f.mat', name, alpha_h2)), ...
            'prices','ledger','kpis','params');
    end

    % 协同增益
    A = KPI.system_cost_total(KPI.Case=="Case1_None");
    B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
    C = KPI.system_cost_total(KPI.Case=="Case3_H2");
    D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");
    Delta = D - (B + C - A);

    fprintf('  >>> alpha_h2 = %.2f 时协同增益 Delta = %.3f (负值 = 协同)\n', ...
        alpha_h2, Delta);

    KPI.alpha_h2 = alpha_h2 * ones(height(KPI),1);
    KPI.Delta    = Delta   * ones(height(KPI),1);
    KPI = KPI(:,{'alpha_h2','Case','grid_cost','carbon_cost','agent_om', ...
                 'system_cost_total','renew_ratio','peak_valley_grid', ...
                 'soc_esa_range','soc_eva_range','cycle_esa','cycle_eva','Delta'});

    RESULTS = [RESULTS; KPI]; %#ok<AGROW>
end

writetable(RESULTS, 'results/scan_h2_capacity.csv');
disp('所有扫描结果：');
disp(RESULTS);

% 画 Delta-α_h2 曲线
alphas = unique(RESULTS.alpha_h2);
Delta_vals = zeros(numel(alphas),1);
for k = 1:numel(alphas)
    idx = find(RESULTS.alpha_h2 == alphas(k), 1, 'first');
    Delta_vals(k) = RESULTS.Delta(idx);
end

figure('Color','w');
plot(alphas, Delta_vals, '-o','LineWidth',1.5);
grid on;
xlabel('\alpha_{H2} (P2G/FC 容量倍率)');
ylabel('\Delta = D - (B + C - A)');
title('V2G + 氢能 协同增益随 H2 容量倍率变化');

end
