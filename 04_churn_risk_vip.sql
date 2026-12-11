
/* 앞의 01~02 파일에서 만든 뷰(v_top20_customer, v_top20_grade)가 있어야 한다. */

/* 참고. <데이터 설명>
1. 기존 고객의 구매가 2017년 10월 초에 한꺼번에 끈긴다
2. 2017-06-30을 기준으로 계산하면 쿠폰없이도 기존 고객이 잘 돌아왔음
3. 기준 시점을 2017-10-31로 하면 기존 고객 복귀가 0 
＝＞　따라서　"여러 시점의 평균을 구해서 이탈 위험 VIP의 자연복귀율을 계산"하기.　*/

/* 0. 기준일을 바꿔 등급을 다시 계산하는 함수(2018.01.31-> 2017.09.30 (Q15, Q16에서 사용) */
CREATE FUNCTION fn_vip_grade (@as_of DATE)
RETURNS TABLE
AS RETURN
(
WITH config AS (
    SELECT CAST(0.20 AS FLOAT) AS top_pct, 5 AS n_tier,
           2 AS churn_r_max, 3 AS churn_f_min, 4 AS vip_min, 3 AS pot_min
),
cust AS (
    SELECT o.customer_id,
           SUM(oi.item_total)         AS monetary,
           COUNT(DISTINCT o.order_id) AS frequency,
           DATEDIFF(DAY, MAX(o.order_date), DATEADD(DAY, 1, @as_of)) AS recency_days
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_date < DATEADD(DAY, 1, @as_of)
      AND o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
    GROUP BY o.customer_id
),
ranked AS (
    SELECT c.*, CUME_DIST() OVER (ORDER BY c.monetary DESC) AS pct_rank FROM cust c
),
top_cust AS (
    SELECT rk.customer_id, rk.monetary, rk.frequency, rk.recency_days
    FROM ranked rk CROSS JOIN config cf WHERE rk.pct_rank <= cf.top_pct
),
scored AS (
    SELECT t.customer_id, t.monetary, t.frequency, t.recency_days,
           CAST(CEILING(cf.n_tier * CUME_DIST() OVER (ORDER BY t.recency_days DESC)) AS INT) AS r,
           CAST(CEILING(cf.n_tier * CUME_DIST() OVER (ORDER BY t.frequency)) AS INT) AS f,
           CAST(CEILING(cf.n_tier * CUME_DIST() OVER (ORDER BY t.monetary))  AS INT) AS m
    FROM top_cust t CROSS JOIN config cf
)
SELECT s.customer_id, s.monetary, s.frequency, s.recency_days, s.r, s.f, s.m,
       CASE
           WHEN s.r <= cf.churn_r_max AND s.f >= cf.churn_f_min                 THEN N'이탈 위험 VIP'
           WHEN s.r >= cf.vip_min AND s.f >= cf.vip_min AND s.m >= cf.vip_min   THEN N'VVIP'
           WHEN s.r >= cf.pot_min AND s.f >= cf.pot_min AND s.m >= cf.pot_min   THEN N'잠재 VIP'
           ELSE N'일반 VIP'
       END AS vip_grade
FROM scored s CROSS JOIN config cf
);



/* 0-1. 함수 검산　*/
SELECT vip_grade, COUNT(*) AS 고객수
FROM dbo.fn_vip_grade('2018-01-31')
GROUP BY vip_grade;


/* Q14 */
-- 등급별 최근 구매 경과일 분포　- 2018.01.31 기준
SELECT DISTINCT vip_grade AS 등급,
       COUNT(*) OVER (PARTITION BY vip_grade) AS 고객수,
       CAST(PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY recency_days) OVER (PARTITION BY vip_grade) AS DECIMAL(6,0)) AS 하위25,
       CAST(PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY recency_days) OVER (PARTITION BY vip_grade) AS DECIMAL(6,0)) AS 중앙값,
       CAST(PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY recency_days) OVER (PARTITION BY vip_grade) AS DECIMAL(6,0)) AS 상위25
FROM v_top20_grade
ORDER BY 중앙값;


/* Q15 */　
-- 월말 시점별 14일 자연복귀율 (베이스라인- 마케팅이 없었을 때　돌아오는　사람들의 값)
DECLARE @window   INT  = 14;           -- 복귀를 보는 기간(일)
DECLARE @data_end DATE = '2017-09-30'; -- 기존 고객 데이터가 정상인 마지막 날

WITH months AS (
    SELECT CAST('2015-12-31' AS DATE) AS as_of
    UNION ALL
    SELECT EOMONTH(DATEADD(MONTH, 1, as_of))
    FROM months
    WHERE EOMONTH(DATEADD(MONTH, 1, as_of)) <= DATEADD(DAY, -@window, @data_end)
),
snap AS (   -- 각 월말의 이탈 위험 VIP가 이후 @window일 안에 다시 주문했는가
    SELECT m.as_of, g.customer_id,
           CASE WHEN EXISTS (
                SELECT 1 FROM orders o
                WHERE o.customer_id = g.customer_id
                  AND o.order_date >= DATEADD(DAY, 1, m.as_of)
                  AND o.order_date <  DATEADD(DAY, @window + 1, m.as_of)
                  AND o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
           ) THEN 1 ELSE 0 END AS returned
    FROM months m
    CROSS APPLY dbo.fn_vip_grade(m.as_of) g
    WHERE g.vip_grade = N'이탈 위험 VIP'
),
monthly AS (
    SELECT as_of, COUNT(*) AS n, SUM(returned) AS ret
    FROM snap
    GROUP BY as_of
)
SELECT as_of AS 기준월말, n AS 이탈위험인원, ret AS 복귀인원,
       CAST(100.0 * ret / n AS DECIMAL(5,1)) AS 복귀율_pct,
       CAST(100.0 * SUM(ret) OVER () / SUM(n) OVER () AS DECIMAL(5,1)) AS 가중평균_전체
FROM monthly
ORDER BY as_of
OPTION (MAXRECURSION 100);


/* 쿠폰 만료일을　１４일로　설정한　이유 */
/* Q16 */　
-- ［근거１］
-- 이탈 위험 VIP의 누적 자연복귀율(월말 시점을 합산)
DECLARE @last_asof DATE = '2017-06-30';   -- 90일 관찰이 2017-09-30 안에 끝나는 마지막 시점

WITH months AS (
    SELECT CAST('2015-12-31' AS DATE) AS as_of
    UNION ALL
    SELECT EOMONTH(DATEADD(MONTH, 1, as_of))
    FROM months
    WHERE EOMONTH(DATEADD(MONTH, 1, as_of)) <= @last_asof
),
risk AS (
    SELECT m.as_of, g.customer_id
    FROM months m
    CROSS APPLY dbo.fn_vip_grade(m.as_of) g
    WHERE g.vip_grade = N'이탈 위험 VIP'
),
back AS (   -- 기준일 다음 날부터 처음 다시 주문할 때까지 걸린 일수
    SELECT r.as_of, r.customer_id,
           DATEDIFF(DAY, DATEADD(DAY, 1, r.as_of),
                    (SELECT MIN(o.order_date)
                     FROM orders o
                     WHERE o.customer_id = r.customer_id
                       AND o.order_date >= DATEADD(DAY, 1, r.as_of)
                       AND o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD'))) AS days_to_return
    FROM risk r
)
SELECT k.days AS 경과일수,
       SUM(CASE WHEN b.days_to_return < k.days THEN 1 ELSE 0 END) AS 복귀인원,
       COUNT(*) AS 전체인원,
       CAST(100.0 * SUM(CASE WHEN b.days_to_return < k.days THEN 1 ELSE 0 END) / COUNT(*)
            AS DECIMAL(5,1)) AS 누적자연복귀율_pct
FROM back b
CROSS JOIN (VALUES (3), (7), (10), (14), (21), (30), (45), (60), (90)) k(days)
GROUP BY k.days
ORDER BY k.days
OPTION (MAXRECURSION 100);


/* Q17 */
-- ［근거2］
-- 상위 20% 고객의 재주문 간격 분포(일)
WITH ord AS (
    SELECT o.customer_id, o.order_date,
           LAG(o.order_date) OVER (PARTITION BY o.customer_id
                                   ORDER BY o.order_date, o.order_id) AS prev_date
    FROM orders o
    JOIN v_top20_customer t ON t.customer_id = o.customer_id
    WHERE o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
),
gap AS (
    SELECT DATEDIFF(DAY, prev_date, order_date) AS gap_days
    FROM ord
    WHERE prev_date IS NOT NULL
)
SELECT TOP 1
       COUNT(*) OVER () AS 간격수,
       CAST(PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY gap_days) OVER () AS DECIMAL(6,0)) AS p10,
       CAST(PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY gap_days) OVER () AS DECIMAL(6,0)) AS p25,
       CAST(PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY gap_days) OVER () AS DECIMAL(6,0)) AS 중앙값,
       CAST(PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY gap_days) OVER () AS DECIMAL(6,0)) AS p75,
       CAST(PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY gap_days) OVER () AS DECIMAL(6,0)) AS p90
FROM gap;


/* 쿠폰 한도정하기 */
/* Q18 */
-- 이탈 위험 VIP의 객단가와 이익률　
SELECT COUNT(DISTINCT g.customer_id) AS 고객수,
       CAST(SUM(oi.item_total) * 1.0 / COUNT(DISTINCT o.order_id) AS DECIMAL(10,1)) AS 객단가,
       CAST(100.0 * SUM(oi.item_profit) / SUM(oi.item_total) AS DECIMAL(5,2))    AS 이익률_pct
FROM v_top20_grade g
JOIN orders      o  ON o.customer_id = g.customer_id
JOIN order_items oi ON oi.order_id    = o.order_id
WHERE g.vip_grade = N'이탈 위험 VIP'
  AND o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD');


/* Q19 */
-- 1. 카테고리별 이익률
CREATE VIEW v_cat_margin AS
SELECT c.category_name,
       SUM(oi.item_profit) * 1.0 / SUM(oi.item_total) AS margin
FROM order_items oi
JOIN orders     o ON o.order_id = oi.order_id
JOIN products   p ON p.product_card_id = oi.product_card_id
JOIN categories c ON c.category_id = p.category_id
WHERE o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
GROUP BY c.category_name;

-- 2. 이탈 위험 VIP의 마지막 구매 카테고리와 객단가
CREATE VIEW v_risk_last_cat AS
WITH last_order AS (
    SELECT customer_id, order_id,
           ROW_NUMBER() OVER (PARTITION BY customer_id
                              ORDER BY order_date DESC, order_id DESC) AS rn
    FROM orders
    WHERE order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
),
last_cat AS (   -- 마지막 주문에서 금액이 가장 큰 카테고리
    SELECT lo.customer_id, c.category_name,
           ROW_NUMBER() OVER (PARTITION BY lo.customer_id
                              ORDER BY SUM(oi.item_total) DESC) AS rk
    FROM last_order lo
    JOIN order_items oi ON oi.order_id = lo.order_id
    JOIN products    p  ON p.product_card_id = oi.product_card_id
    JOIN categories  c  ON c.category_id = p.category_id
    WHERE lo.rn = 1
    GROUP BY lo.customer_id, c.category_name
)
SELECT g.customer_id, g.monetary * 1.0 / g.frequency AS aov, lc.category_name
FROM v_top20_grade g
JOIN last_cat lc ON lc.customer_id = g.customer_id AND lc.rk = 1
WHERE g.vip_grade = N'이탈 위험 VIP';

-- 3. 카테고리별 쿠폰 설계 (자연복귀율 0.061, 이끌림 강도 κ = 1 기준)
CREATE VIEW v_coupon_design AS
SELECT category_name, n, aov, m,
       m - 0.061 AS cap,
       CASE WHEN m - 0.061 > 0 THEN FLOOR(100 * (m - 0.061) / 2) / 100.0 END AS d
FROM (SELECT r.category_name,
             COUNT(*)                AS n,
             AVG(r.aov)              AS aov,
             ROUND(MAX(c.margin), 3) AS m
      FROM v_risk_last_cat r
      JOIN v_cat_margin c ON c.category_name = r.category_name
      GROUP BY r.category_name) AS t;

-- 쿠폰 설계표
SELECT category_name AS 카테고리, n AS 대상인원,
       CAST(100 * m   AS DECIMAL(5,1)) AS 이익률_pct,
       CAST(100 * cap AS DECIMAL(5,1)) AS 쿠폰상한_pct,
       CAST(100 * d   AS DECIMAL(4,1)) AS 쿠폰률_pct,
       CAST(aov AS DECIMAL(8,0))       AS 평균객단가_달러,
       CAST(FLOOR(d * aov / 5) * 5 AS INT)  AS 쿠폰금액_달러,
       CAST(CEILING(aov / 10) * 10 AS INT)  AS 최소주문금액_달러
FROM v_coupon_design
WHERE d > 0
ORDER BY n DESC;


/* Q20 */
-- 기대 결과: κ=0.5 순이익 -212 / κ=1 504 / κ=2 1,935 (달러)
-- Q20. 이끌림 강도(κ)별 복귀 인원과 순이익 (Q19 쿠폰 기준)
SELECT k.kappa AS 실제_kappa,
       SUM(n) AS 발송인원,
       CAST(SUM(n * (0.061 + k.kappa * d)) AS DECIMAL(8,1)) AS 복귀인원,
       CAST(SUM(n * k.kappa * d)           AS DECIMAL(8,1)) AS 증분복귀인원,
       CAST(SUM(n * aov * (k.kappa * d * (m - d) - 0.061 * d)) AS DECIMAL(12,0)) AS 순이익
FROM v_coupon_design
CROSS JOIN (VALUES (0.5), (1.0), (2.0)) k(kappa)
WHERE d > 0
GROUP BY k.kappa
ORDER BY k.kappa;


/* Q21 */
-- 할인율별 손익분기 시뮬레이션
DECLARE @N   INT   = 1033;    -- 이탈 위험 VIP 인원
DECLARE @aov FLOAT = 570.0;   -- Q18의 객단가
DECLARE @m   FLOAT = 0.118;   -- Q18의 이익률
DECLARE @nat FLOAT = 0.061;   -- Q15의 자연복귀율

SELECT d.할인율_pct,
       CASE WHEN @m - d.d > 0 THEN CAST(@nat / (@m - d.d) AS DECIMAL(6,2)) END AS 손익분기_kappa,
       k.kappa AS 반응세기_kappa,
       CAST(@N * @aov * (k.kappa * d.d * (@m - d.d) - @nat * d.d) AS DECIMAL(12,0)) AS 순이익,
       CASE WHEN k.kappa * d.d * (@m - d.d) > @nat * d.d THEN N'이익' ELSE N'손실' END AS 판정
FROM (VALUES (5, 0.05), (10, 0.10), (15, 0.15)) d(할인율_pct, d)
CROSS JOIN (VALUES (0.5), (1.0), (2.0)) k(kappa)
ORDER BY d.할인율_pct, k.kappa;



/* 증명－이 데이터에서 기존 고객의 주문이 2017년 10월 초에 일제히 끊겨, 그 뒤 시점은 고객이 돌아오지 않은 것처럼 보임 */
-- 증명: 기존 고객의 주문이 2017년 10월 초에 끊기는지 확인
WITH valid AS (
    SELECT order_id, customer_id, order_date
    FROM orders
    WHERE order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
),
first_order AS (   -- 고객별 첫 주문일
    SELECT customer_id, MIN(order_date) AS first_date
    FROM valid
    GROUP BY customer_id
)
SELECT FORMAT(v.order_date, 'yyyy-MM') AS 주문월,
       CASE WHEN f.first_date < '2017-10-01' THEN N'기존 고객'
            ELSE N'2017-10 이후 첫 주문 고객' END AS 고객구분,
       COUNT(*)                       AS 주문수,
       COUNT(DISTINCT v.customer_id)  AS 고객수,
       MAX(v.order_date)              AS 마지막_주문일시
FROM valid v
JOIN first_order f ON f.customer_id = v.customer_id
WHERE v.order_date >= '2017-06-01'
GROUP BY FORMAT(v.order_date, 'yyyy-MM'),
         CASE WHEN f.first_date < '2017-10-01' THEN N'기존 고객'
              ELSE N'2017-10 이후 첫 주문 고객' END
ORDER BY 주문월, 고객구분;

