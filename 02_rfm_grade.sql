/* Q6 */
-- 상위 20% 고객의 R, F, M 원값
CREATE VIEW v_top20_rfm AS
SELECT t.customer_id,
       DATEDIFF(DAY, t.last_order_date,
                (SELECT DATEADD(DAY, 1, MAX(order_date))
                 FROM orders
                 WHERE order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD'))) AS recency_days,
       t.order_cnt AS frequency,
       t.ltv       AS monetary
FROM v_top20_customer t;


/* Q7 */
-- R, F, M 점수
CREATE OR ALTER VIEW v_top20_rfm_score AS
SELECT customer_id, recency_days, frequency, monetary,
       CAST(CEILING(5 * CUME_DIST() OVER (ORDER BY recency_days DESC)) AS INT) AS r_score,
       CAST(CEILING(5 * CUME_DIST() OVER (ORDER BY frequency))         AS INT) AS f_score,
       CAST(CEILING(5 * CUME_DIST() OVER (ORDER BY monetary))          AS INT) AS m_score
FROM v_top20_rfm;


/* Q8 */
-- 등급 분류
CREATE VIEW v_top20_grade AS
SELECT customer_id, recency_days, frequency, monetary,
       r_score, f_score, m_score,
       CASE WHEN r_score <= 2 AND f_score >= 3                  THEN N'이탈 위험 VIP'
            WHEN r_score >= 4 AND f_score >= 4 AND m_score >= 4 THEN N'VVIP'
            WHEN r_score >= 3 AND f_score >= 3 AND m_score >= 3 THEN N'잠재 VIP'
            ELSE N'일반 VIP'
       END AS vip_grade
FROM v_top20_rfm_score;


/* Q9　*/
-- 등급별 집계
SELECT vip_grade                                            AS 등급,
       COUNT(*)                                             AS 고객수,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1))       AS 고객비율_pct,
       CAST(AVG(1.0 * frequency) AS DECIMAL(6,2))           AS 평균주문횟수,
       CAST(AVG(monetary) AS DECIMAL(12,0))                 AS 평균누적금액,
       CAST(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER () AS DECIMAL(5,1)) AS 매출비중_상위20내_pct,
       CAST(100.0 * SUM(monetary)
            / (SELECT SUM(ltv) FROM v_customer_ltv) AS DECIMAL(5,1))        AS 매출비중_전체대비_pct
FROM v_top20_grade
GROUP BY vip_grade
ORDER BY CASE vip_grade
             WHEN N'VVIP'          THEN 1
             WHEN N'잠재 VIP'      THEN 2
             WHEN N'이탈 위험 VIP' THEN 3
             ELSE 4 END;

-- 검산: 한 고객이 한 등급에만 들어갔는지
SELECT COUNT(*) AS 행수, COUNT(DISTINCT customer_id) AS 고객수 
FROM v_top20_grade;

