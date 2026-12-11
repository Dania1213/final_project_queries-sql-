
/* Q1 */
-- 유효 주문 기준 고객별 누적 구매금액(LTV)
CREATE VIEW v_customer_ltv AS
SELECT o.customer_id,
       SUM(oi.item_total)         AS ltv,
       COUNT(DISTINCT o.order_id) AS order_cnt,
       MAX(o.order_date)          AS last_order_date
FROM orders o
JOIN order_items oi ON oi.order_id = o.order_id
WHERE o.order_status NOT IN ('CANCELED', 'SUSPECTED_FRAUD')
GROUP BY o.customer_id;


SELECT COUNT(*) AS 유효고객수, SUM(ltv) AS 유효매출 FROM v_customer_ltv;
GO


/* Q2 */
-- 상위 20% 고객
CREATE VIEW v_top20_customer AS
SELECT customer_id, ltv, order_cnt, last_order_date
FROM (SELECT customer_id, ltv, order_cnt, last_order_date,
             CUME_DIST() OVER (ORDER BY ltv DESC) AS pct_rank
      FROM v_customer_ltv) AS t
WHERE pct_rank <= 0.2;

SELECT COUNT(*) AS 상위20_고객수 FROM v_top20_customer;



/* Q3 */
-- 상위 20% 고객 수와 매출 비중
SELECT COUNT(*)                                        AS 상위20_고객수,
       SUM(t.ltv)                                      AS 상위20_매출,
       (SELECT SUM(ltv) FROM v_customer_ltv)           AS 전체_매출,
       CAST(100.0 * SUM(t.ltv)
            / (SELECT SUM(ltv) FROM v_customer_ltv)
            AS DECIMAL(5,1))                           AS 매출비중_pct
FROM v_top20_customer t;



/* Q4　*/
-- CUME_DIST 방식과 TOP PERCENT 방식의 고객 수 비교
SELECT (SELECT COUNT(*) FROM v_top20_customer) AS cume_dist_방식,
       (SELECT COUNT(*)
        FROM (SELECT TOP (20) PERCENT customer_id
              FROM v_customer_ltv
              ORDER BY ltv DESC) AS t)         AS top_percent_방식;



/* Q5 */
-- 상위 20% 고객의 구매 횟수 범위
SELECT COUNT(*)       AS 고객수,
       MIN(order_cnt) AS 최소구매횟수,
       MAX(order_cnt) AS 최대구매횟수,
       SUM(CASE WHEN order_cnt < 3 THEN 1 ELSE 0 END) AS 구매3회미만고객
 FROM v_top20_customer;


