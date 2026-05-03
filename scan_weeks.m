function scan_weeks()
% 多周/季节鲁棒性实验：
% 对多个代表性周（week_id）重复运行四情景，比较协同增益 Delta 的变化。
% 升级点：
%   1) week_list 扩展为更多周，增强统计意义；
%   2) 除 Delta 外同步记录电网友好性/碳排等解释型指标；
%   3) 输出折线 + 箱线图两种呈现。

    %% ===== 1) 选择要扫描的周 =====
    % 覆盖冬/春/夏/秋（可按需要调整）
    week_list = [2 6 10 14 18 22 26 30 34 38 42 46];
    nW = numel(week_list);

    % 结果矩阵：
    % [week_id, A_None, B_V2G, C_H2, D_V2G_H2, Delta, max_ramp, peak_valley, carbon_kg]
    results = nan(nW, 9);

    for i = 1:nW
        w = week_list(i);
        fprintf('\n============================\n');
        fprintf('>>> 扫描第 %d 周\n', w);

        KPI = run_cases_week(w);

        A = KPI.system_cost_total(KPI.Case=="Case1_None");
        B = KPI.system_cost_total(KPI.Case=="Case2_V2G");
        C = KPI.system_cost_total(KPI.Case=="Case3_H2");
        D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

        Delta = D - (B + C - A);

        % 取 Case4 的解释型指标（也可改为取 A/B/C 各自的）
        sub4 = KPI(KPI.Case=="Case4_V2G_H2", :);
        max_ramp    = safe_get(sub4,'max_ramp_grid',NaN);
        peak_valley = safe_get(sub4,'peak_valley_grid',NaN);
        carbon_kg   = safe_get(sub4,'carbon_kg_total',NaN);

        results(i,:) = [w, A, B, C, D, Delta, max_ramp, peak_valley, carbon_kg];
    end

    %% ===== 2) 保存多周结果 =====
    if ~exist('results','dir')
        mkdir results;
    end

    tbl = array2table(results, ...
        'VariableNames', {'week','A_None','B_V2G','C_H2','D_V2G_H2','Delta', ...
                          'max_ramp_case4','peak_valley_case4','carbon_kg_case4'});

    writetable(tbl, fullfile('results','scan_weeks.csv'));
    disp('多周鲁棒性结果已保存到 results/scan_weeks.csv');
    disp(tbl);

    %% ===== 3) 图 1：协同增益随周变化（折线） =====
    figure('Name','Multi-week robustness (Delta)','Color','w','Position',[120 120 900 360]);
    plot(tbl.week, tbl.Delta, '-o', 'LineWidth',1.5, 'MarkerSize',6);
    grid on;
    xlabel('week index (一年的第几周)');
    ylabel('\Delta = D - (B + C - A)');
    title('V2G + 氢能 协同增益的多周/季节鲁棒性（折线）');

    %% ===== 4) 图 2：协同增益分布（箱线图） =====
    figure('Name','Multi-week robustness (Boxplot)','Color','w','Position',[120 520 900 360]);
    boxplot(tbl.Delta, 'Notch','on');
    grid on;
    ylabel('\Delta');
    title('V2G + 氢能 协同增益的多周分布（箱线图）');

    %% ===== 5) 图 3：电网友好性与碳排（Case4） =====
    figure('Name','Grid friendliness & CO2 (Case4)','Color','w','Position',[120 920 900 360]);
    tiledlayout(1,3,'Padding','compact','TileSpacing','compact');

    nexttile;
    plot(tbl.week, tbl.max_ramp_case4, '-o','LineWidth',1.2);
    grid on; xlabel('week'); ylabel('Max ramp'); title('Max ramp (Case4)');

    nexttile;
    plot(tbl.week, tbl.peak_valley_case4, '-o','LineWidth',1.2);
    grid on; xlabel('week'); ylabel('Peak-Valley'); title('Peak-Valley (Case4)');

    nexttile;
    plot(tbl.week, tbl.carbon_kg_case4, '-o','LineWidth',1.2);
    grid on; xlabel('week'); ylabel('kg CO2'); title('CO2 total (Case4)');

end

function v = safe_get(tbl, name, default)
v = default;
if istable(tbl) && ~isempty(tbl) && ismember(name, tbl.Properties.VariableNames)
    v = tbl.(name);
    if iscell(v), v = v{1}; end
    if numel(v) > 1, v = v(1); end
end
end
