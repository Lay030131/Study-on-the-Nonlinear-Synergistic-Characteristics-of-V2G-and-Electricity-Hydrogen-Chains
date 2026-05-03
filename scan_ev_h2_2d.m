function scan_ev_h2_2d()
% 二维扫描：EV 容量倍率 α_EV × H2 功率容量倍率 α_H2
% 在每个 (α_EV, α_H2) 组合下，分别求解四种情景：
%   Case1_None / Case2_V2G / Case3_H2 / Case4_V2G_H2
% 然后计算协同增益 Δ = D - (B + C - A)，并画成热力图。

rng(2025,'combRecursive');
addpath(genpath('src'));

%% 1) 数据与基础参数（与 scan_eva_capacity / scan_h2_capacity 一致）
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

% 价格初值
p0.ks_e = 0.25*ones(Ttake,1);
p0.ks_h = 0.05*ones(Ttake,1);
p0.ks_c = 0.12*ones(Ttake,1);
p0.rb_e = 0.05*ones(Ttake,1);
p0.rb_h = 0.03*ones(Ttake,1);
p0.pc   = 0.02*ones(Ttake,1);

% 基础设备参数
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

%% 2) 要扫描的 α_EV 与 α_H2 列表
alpha_ev_list = [0.5 1.0 1.5 2.0 3.0];
alpha_h2_list = [0.5 1.0 1.5 2.0 3.0];

nEv = numel(alpha_ev_list);
nH2 = numel(alpha_h2_list);

Delta_mat = zeros(nH2, nEv);   % 用来画热力图
RESULTS   = table();           % 汇总表（便于导出 CSV）

%% 3) 双层循环：对每个 (α_EV, α_H2) 组合跑四情景
for ih = 1:nH2
    alpha_h2 = alpha_h2_list(ih);

    for ie = 1:nEv
        alpha_ev = alpha_ev_list(ie);
        fprintf('\n===== 扫描 α_EV = %.2f, α_H2 = %.2f =====\n', alpha_ev, alpha_h2);

        % 按倍率放大 EV 与 H2 参数
        base_alpha        = base;
        base_alpha.E_eva  = alpha_ev * base.E_eva;
        base_alpha.P_eva  = alpha_ev * base.P_eva;
        base_alpha.P_p2g  = alpha_h2 * base.P_p2g;
        base_alpha.P_fc   = alpha_h2 * base.P_fc;

        KPI = table();  % 当前 (α_EV, α_H2) 下四情景 KPI

        for iCase = 1:size(cases,1)
            name   = string(cases{iCase,1});
            eva_on = cases{iCase,2};
            h2_on  = cases{iCase,3};

            params = base_alpha;
            if ~eva_on
                % 关闭 V2G：只把功率关掉，容量留着以避免 1/E_eva 出问题
                params.P_eva = 0;
            end
            if ~h2_on
                % 关闭 H2：P2G/FC 功率置零
                params.P_p2g = 0;
                params.P_fc  = 0;
            end

            fprintf('  -> Running %s ...\n', name);

            % 上层 GA
            [x_opt, ~] = leader_ga(p0, params);

            % 拆回价格
            prices = struct();
            prices.ks_e = x_opt(1:Ttake);
            prices.ks_h = x_opt(Ttake+1:2*Ttake);
            prices.ks_c = x_opt(2*Ttake+1:3*Ttake);
            prices.rb_e = x_opt(3*Ttake+1:4*Ttake);
            prices.rb_h = x_opt(4*Ttake+1:5*Ttake);
            prices.pc   = x_opt(5*Ttake+1:6*Ttake);

            % 下层 MILP 出清
            [ledger, kpis] = follower_dispatch_milp(prices, params);

            % 构造一行 KPI
            newRow = table( ...
                name, ...
                kpis.grid_cost, kpis.carbon_cost, kpis.agent_om, kpis.system_cost_total, ...
                kpis.renew_ratio, kpis.peak_valley_grid, ...
                kpis.soc_esa_range, kpis.soc_eva_range, ...
                kpis.cycle_esa, kpis.cycle_eva, ...
                alpha_ev, alpha_h2, ...
                'VariableNames', {'Case','grid_cost','carbon_cost','agent_om','system_cost_total', ...
                                  'renew_ratio','peak_valley_grid', ...
                                  'soc_esa_range','soc_eva_range', ...
                                  'cycle_esa','cycle_eva', ...
                                  'alpha_ev','alpha_h2'});

            KPI = [KPI; newRow]; %#ok<AGROW>

            % 保存该算例的完整结果（可选）
            save(fullfile('results', ...
                sprintf('%s_ev%.2f_h2%.2f.mat', name, alpha_ev, alpha_h2)), ...
                'prices','ledger','kpis','params');
        end

        % 计算该 (α_EV, α_H2) 下的协同增益 Δ
        A = KPI.system_cost_total(KPI.Case=="Case1_None");
        B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
        C = KPI.system_cost_total(KPI.Case=="Case3_H2");
        D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");
        Delta = D - (B + C - A);

        fprintf('  >>> α_EV = %.2f, α_H2 = %.2f 时 Δ = %.3f (负值 = 协同)\n', ...
                alpha_ev, alpha_h2, Delta);

        % 将 Δ 写回表，并记录到矩阵
        KPI.Delta = Delta * ones(height(KPI),1);
        Delta_mat(ih, ie) = Delta;

        % 汇总到总表
        RESULTS = [RESULTS; KPI]; %#ok<AGROW>
    end
end

%% 4) 导出 CSV
writetable(RESULTS, 'results/scan_ev_h2_2d.csv');
disp('二维扫描结果（部分）：');
disp(RESULTS(1:min(12,height(RESULTS)), :));

%% 5) 画协同热力图（更清晰版本）

[EV_grid, H2_grid] = meshgrid(alpha_ev_list, alpha_h2_list);

figure('Color','w');

% 用等高填色，数量级小就 20 个等级就行
contourf(EV_grid, H2_grid, Delta_mat, 20, 'LineColor', 'none');
colorbar;
set(gca,'XTick',alpha_ev_list, 'YTick',alpha_h2_list, 'YDir','normal');
xlabel('\alpha_{EV} (EV 容量倍率)');
ylabel('\alpha_{H2} (P2G/FC 功率倍率)');
title('\Delta = D - (B + C - A) 协同增益热力图');

hold on;

figure('Color','w');
surf(EV_grid, H2_grid, Delta_mat, 'EdgeColor','none');
xlabel('\alpha_{EV}'); ylabel('\alpha_{H2}'); zlabel('\Delta');
title('\Delta(\alpha_{EV}, \alpha_{H2}) 协同增益三维曲面');
grid on; view(45,30);

% 画出 Δ = 0 的等高线（协同/冲突分界线）
% [C,h] = contour(EV_grid, H2_grid, Delta_mat, [0 0], 'k', 'LineWidth', 1.5);
% clabel(C, h, 'LabelSpacing', 300, 'FontSize', 9, 'Color', 'k');

% 可选：在每个采样点上标注 Δ 的数值，方便对照
for ih = 1:numel(alpha_h2_list)
    for ie = 1:numel(alpha_ev_list)
        text(alpha_ev_list(ie), alpha_h2_list(ih), ...
            sprintf('%.1f', Delta_mat(ih,ie)), ...
            'HorizontalAlignment','center', ...
            'VerticalAlignment','middle', ...
            'Color','w', 'FontSize',8, 'FontWeight','bold');
    end
end


end
