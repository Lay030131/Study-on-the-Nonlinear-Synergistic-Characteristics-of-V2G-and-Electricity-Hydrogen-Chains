function scan_p2g_efficiency()
% 扫描 P2G 效率对协同增益的影响
%
% 调用方式：
%   scan_p2g_efficiency

    % ===== 1) 要扫描的 P2G 效率列表 =====
    eta_p2g_list = [0.60, 0.65, 0.70, 0.75, 0.80];

    % 结果矩阵：[eta_p2g, A_None, B_V2G, C_H2, D_V2G_H2, Delta]
    results = zeros(numel(eta_p2g_list), 6);

    for k = 1:numel(eta_p2g_list)
        eta_p2g = eta_p2g_list(k);
        fprintf('\n>>> 扫描 η_p2g = %.2f\n', eta_p2g);

        % ---- 2) 调用 run_cases，得到当前效率下的四情景 KPI ----
        KPI = run_cases(eta_p2g);   % 注意：run_cases 已支持可选输入

        % ---- 3) 提取四个情景的 system_cost_total ----
        A = KPI.system_cost_total(KPI.Case=="Case1_None");
        B = KPI.system_cost_total(KPI.Case=="Case2_V2G"); 
        C = KPI.system_cost_total(KPI.Case=="Case3_H2");
        D = KPI.system_cost_total(KPI.Case=="Case4_V2G_H2");

        % ---- 4) 计算协同增益 Delta ----
        Delta = D - (B + C - A);

        results(k,:) = [eta_p2g, A, B, C, D, Delta];
    end

    % ===== 5) 保存结果到 CSV =====
    if ~exist('results','dir')
        mkdir('results');
    end

    tbl = array2table(results, ...
        'VariableNames', {'eta_p2g','A_None','B_V2G','C_H2','D_V2G_H2','Delta'});
    writetable(tbl, fullfile('results','scan_p2g_efficiency.csv'));

    % ===== 6) 画协同增益折线图 =====
    figure;
    plot(tbl.eta_p2g, tbl.Delta, '-o', 'LineWidth', 1.5, 'MarkerSize', 6);
    grid on;
    xlabel('\eta_{P2G}');
    ylabel('\Delta = D - (B + C - A)');
    title('V2G + 氢能 协同增益随 P2G 效率变化');

end
