function plot_cases_vs_beta_carbon()
    T = readtable('results/scan_carbon_price.csv');

    cases = {'Case1_None','Case2_V2G','Case3_H2','Case4_V2G_H2'};
    figure('Color','w'); hold on;

    for i = 1:4
        idx = strcmp(T.Case, cases{i});
        beta = T.beta_carbon(idx);
        cost = T.system_cost_total(idx);

        % 按 beta 排一下，避免折线“乱穿”
        [beta, order] = sort(beta);
        cost = cost(order);

        plot(beta, cost, '-o', 'LineWidth', 1.5, 'DisplayName', cases{i});
    end

    grid on;
    xlabel('\beta_{carbon} （碳成本权重/碳价倍数）');
    ylabel('system\_cost\_total');
    title('四种情景的系统总成本随碳价权重变化');
    legend('Location','best');
end
