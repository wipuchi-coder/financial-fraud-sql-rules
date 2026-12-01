# Fraud insights from the synthetic demo

PostgreSQL 16.16, seed 42, 150,000 transactions from 90 UTC days. USD amounts are gross and exclude any chargeback recovery. These are measured results from a simulation. In this seed, all labeled fraud injections use the Online channel, so channel comparisons reflect the generator.

| Query | Measured output | Interpretation |
| --- | --- | --- |
| Q1 · Velocity | 226 alerts, with 100 labeled frauds. T000590 was flagged at a 130-second span but was legitimate. | The rule alerts on the third or a later event in the burst. Earlier purchases are not retrospectively flagged. |
| Q2 · Amount | 5,116 alerts, with 107 labeled frauds. Legitimate T044361 was USD 197.18 against a 20-event mean of USD 39.50 and a z-score of 6.8797. | The z-score is sensitive to legitimate spending spikes and excludes the transaction being evaluated. |
| Q3 · Geography | 516 alerts, with 150 labeled frauds. Legitimate T001272 switched merchant country from GB to DE in 3,578 seconds. | Merchant country is a location proxy, especially for online transactions. |
| Q4 · Channel exposure | 650 frauds out of 150,000 (0.4333%), totaling USD 640,783.07. Online contributed all 650 out of 68,272 (0.9521%). | Channel results are seeded by the simulation. The ROLLUP totals reconcile without summing detail and subtotal together. |
| Q5 · Hourly concentration | 04:00 UTC had the highest rate at 7.1882% (68 of 946). 02:00 UTC had USD 178,973.37 in labeled fraud. | Rate per transaction and share of all fraud are different denominators. |
| Q6 · Merchant review | Travel merchant M0431 ranked first: 3 of 99 transactions (3.0303%), totaling USD 69.42. | Materiality and incidence can disagree. A rank is a review cue and does not establish compromise. |
| Q7 · Loss concentration | 82 of 437 affected cardholders (18.76%) accounted for 80.4752% of gross fraud value. | The denominator is affected cardholders and the threshold-crossing row is included. |
| Q8 · Combined rules | 350 TP, 5,486 FP, 300 FN and 143,864 TN. Precision **5.9973%**, recall **53.8462%**. | The OR rule raises 5,836 alerts. Limited precision means investigation workload remains high despite improving detection over any single rule. |

## Cross-checks

- The hourly series reconciled to 150,000 transactions, 650 labeled frauds and USD 640,783.07, matching the ROLLUP grand total. The cardholder Pareto reconciled the same fraud value to the cent.
- The union of transaction IDs in Q1–Q3 matched all 5,836 Q8 alerts, including all 350 true positives. The four confusion cells summed to 150,000.
- Staging and the fact matched at USD 14,325,918.07 in gross transaction value and USD 640,783.07 in fraud value, with no missing dimensions or fan-out.
