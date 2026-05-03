function plot_cases_vs_gamma_ren()
    T = readtable('results/scan_renew_ratio.csv');

    cases = {'Case1_None','Case2_V2G','Case3_H2','Case4_V2G_H2'};
    figure('Color','w'); hold on;

    for i = 1:4
        idx = strcmp(T.Case, cases{i});
        gamma = T.gamma_ren(idx);
        cost  = T.system_cost_total(idx);

        [gamma, order] = sort(gamma);
        cost = cost(order);

        plot(gamma, cost, '-o', 'LineWidth', 1.5, 'DisplayName', cases{i});
    end

    grid on;
    xlabel('\gamma_{ren} （可再生渗透率倍数）');
    ylabel('system\_cost\_total');
    title('四种情景的系统总成本随可再生渗透率变化');
    legend('Location','best');
end
