function run_baseline()
% 固定随机种子，便于复现
rng(2025,'combRecursive');

% 1) 参数&数据（沿用你 main.m 的取数方式）
addpath(genpath('src'));  % 确保能找到函数

% === 数据加载（和你的 main.m 保持一致）===
country  = 'DE';
year_sel = 2019;
opsd = read_opsd('data/time_series_60min_singleindex.csv', country, year_sel);
% 如无 ACN / 碳强度，可暂用占位
ev  = read_acn('data/acndata_sessions.json', year_sel);
ci  = read_ci_gb('data/carbon_intensity_gb.csv', year_sel);
Ttake = 168;                       % 先取一周
opsd  = opsd(1:Ttake,:);           % 截断
if ~isfield(ci,'grid') || numel(ci.grid)<Ttake
    ci.grid = 0.25*ones(Ttake,1);  % 默认碳强度
end
ci.grid = ci.grid(1:Ttake);

% 2) Leader 初值（和你 main.m 一致）
p0 = struct();
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

% 3) 设备与模型参数（先给一套稳妥默认）
params = struct();
params.opsd = opsd;
params.ci   = ci;

% ESA
params.E_esa   = 2.0; 
params.P_esa   = 1.0;
params.SOC0_esa = 0.5;

% EVA
params.E_eva   = 2.0;
params.P_eva   = 1.0;
params.SOC0_eva = 0.5;
params.deg_cost_eva = 0.02;

% P2G/FC
params.P_p2g = 0.8;
params.P_fc  = 0.8;

% === 若原先参数按 MW/MWh 设定，这里转换为 kW/kWh ===
scale_kw = 1000;
params.P_esa = params.P_esa * scale_kw;
params.E_esa = params.E_esa * scale_kw;
params.P_eva = params.P_eva * scale_kw;
params.E_eva = params.E_eva * scale_kw;
params.P_p2g = params.P_p2g * scale_kw;
params.P_fc  = params.P_fc  * scale_kw;


% 效率
params.eta_ch  = 0.95;
params.eta_dis = 0.95;
params.eta_p2g = 0.70;
params.eta_fc  = 0.50;


% 4) Leader-GA + 从层出清（MILP）
[x_opt, trace] = leader_ga(p0, params);        %#ok<ASGLU>
prices.ks_e = x_opt(1:Ttake);
prices.ks_h = x_opt(Ttake+1:2*Ttake);
prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
prices.pc   = x_opt(5*Ttake+1:6*Ttake);

[ledger, kpis] = follower_dispatch_milp(prices, params);

% 5) 打印关键指标
fprintf('energy_balance_err: %.3e\n', kpis.energy_balance_err);
fprintf('grid_cost: %.2f\n',   kpis.grid_cost);
fprintf('carbon_cost: %.2f\n', kpis.carbon_cost);
fprintf('agent_om: %.2f\n',    kpis.agent_om);
fprintf('system_cost_total: %.2f\n', kpis.system_cost_total);

% 6) 画诊断图
plot_diagnostics(prices, ledger);

% 7) 落盘（便于之后对比）
if ~exist('results','dir'), mkdir results; end
save('results/baseline.mat','prices','ledger','kpis','trace','params','country','year_sel');
writetable(ledger,'results/baseline_ledger.csv');
T = (1:Ttake).';
tbl_price = table( ...
    T, ...
    prices.ks_e(:), ...
    prices.rb_e(:), ...
    prices.pc(:), ...
    'VariableNames', {'t','ks_e','rb_e','pc'} );

writetable(tbl_price,'results/baseline_prices.csv');

disp('✅ 基线运行已完成，结果已保存到 results/。');
end
