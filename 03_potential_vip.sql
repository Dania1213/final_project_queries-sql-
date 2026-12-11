/* Q10 */
-- 잠재 VIP와 VVIP 비교 (VVIP = 100 기준 지수)
WITH g AS (
    SELECT vip_grade,
           COUNT(*)                         AS 고객수,
           AVG(1.0 * frequency)             AS 평균주문횟수,
           AVG(monetary * 1.0 / frequency)  AS 평균객단가,
           AVG(monetary)                    AS 평균누적금액
    FROM v_top20_grade
    WHERE vip_grade IN (N'VVIP', N'잠재 VIP')
    GROUP BY vip_grade
)
SELECT vip_grade AS 등급, 고객수,
       CAST(평균주문횟수 AS DECIMAL(6,2)) AS 평균주문횟수,
       CAST(평균객단가   AS DECIMAL(8,1)) AS 평균객단가,
       CAST(평균누적금액 AS DECIMAL(10,0)) AS 평균누적금액,
       CAST(100.0 * 평균주문횟수 / MAX(CASE WHEN vip_grade = N'VVIP' THEN 평균주문횟수 END) OVER () AS DECIMAL(5,1)) AS 빈도_지수,
       CAST(100.0 * 평균객단가   / MAX(CASE WHEN vip_grade = N'VVIP' THEN 평균객단가   END) OVER () AS DECIMAL(5,1)) AS 객단가_지수,
       CAST(100.0 * 평균누적금액 / MAX(CASE WHEN vip_grade = N'VVIP' THEN 평균누적금액 END) OVER () AS DECIMAL(5,1)) AS 누적금액_지수
FROM g
ORDER BY CASE vip_grade WHEN N'VVIP' THEN 1 ELSE 2 END;


/* Q11 */
-- 1. 고객별 구매일 간격
CREATE VIEW v_purchase_gap AS
SELECT customer_id, order_day,
       DATEDIFF(DAY, LAG(order_day) OVER (PARTITION BY customer_id ORDER BY order_day), order_day) AS gap_days
FROM (SELECT DISTINCT customer_id, CAST(order_date AS DATE) AS order_day
      FROM orders
      WHERE order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')) AS d;

-- 2. 고객별 재구매 주기(중앙값, 평균, 표준편차)
CREATE VIEW v_purchase_cycle AS
SELECT customer_id,
       COUNT(gap_days)       AS gap_cnt,
       AVG(gap_days * 1.0)   AS avg_gap,
       STDEV(gap_days * 1.0) AS sd_gap,
       MAX(order_day)        AS last_order_day,
       MAX(median_gap)       AS median_gap
FROM (SELECT customer_id, order_day, gap_days,
             PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY gap_days)
                 OVER (PARTITION BY customer_id) AS median_gap
      FROM v_purchase_gap
      WHERE gap_days IS NOT NULL) AS t
GROUP BY customer_id;


/* Q12 */
-- 잠재 VIP 발송 상태 뷰
CREATE VIEW v_potential_send AS
SELECT g.customer_id, g.frequency, g.monetary,
       c.gap_cnt, c.median_gap, c.last_order_day, g.recency_days,
       DATEADD(DAY, CAST(c.median_gap AS INT), c.last_order_day) AS 예상_다음구매일,
       g.recency_days / NULLIF(c.median_gap, 0)                  AS 경과_주기비,
       CASE WHEN c.gap_cnt < 3                                   THEN N'주기 불명'
            WHEN g.recency_days / NULLIF(c.median_gap, 0) < 0.8  THEN N'아직 이름'
            WHEN g.recency_days / NULLIF(c.median_gap, 0) <= 1.2 THEN N'발송 적기'
            ELSE N'주기 초과'
       END AS 발송_상태
FROM v_top20_grade g
JOIN v_purchase_cycle c ON c.customer_id = g.customer_id
WHERE g.vip_grade = N'잠재 VIP';

-- 발송 명단(경과 주기비가 큰 순)
SELECT * 
FROM v_potential_send 
ORDER BY 경과_주기비 DESC;



/* Q13 */
-- 발송 상태별 인원
SELECT 발송_상태,
       COUNT(*)                                                       AS 고객수,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS 비율_pct,
       CAST(AVG(median_gap) AS DECIMAL(8,1))                          AS 평균_주기일,
       CAST(AVG(monetary) AS DECIMAL(12,0))                           AS 평균누적금액
FROM v_potential_send
GROUP BY 발송_상태
ORDER BY 고객수 DESC;


