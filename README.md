# Vistora AI-ML Assignment – Snowflake + Snowpark Implementation

This project demonstrates an end-to-end pipeline using **Snowflake SQL** and **Snowpark for Python** to build a feature store, train ML models to predict repeat purchases, and deploy scoring logic using Python UDFs. 

Due to constraints in Snowsight (e.g., limited package support, file handling, Python version issues), Python workflows were offloaded to a **local development environment** using the Snowpark client.


---

##  Step-by-Step Execution

### 1.  Snowflake Setup (Snowsight SQL Worksheets)

Run the SQL scripts in the order below using your [Snowsight](https://app.snowflake.com/) worksheet:

```sql
-- Run each script in order
1. 01_setup.sql
2. 02_extract.sql
3. 03_feature_engineering.sql
4. 04_labels.sql
5. 05_training_view.sql
6. 06_stream_task.sql -- Optional: sets up daily feature refresh
````

>  This will create the required database objects: schemas, tables, views, and training data.

---

### 2.  Model Training – Local Python (Snowpark API)

Since Snowflake’s worksheet does not support `scikit-learn` or `file.put()` directly, you must run the `snowpark_modelling.py` script **locally**.

####  Setup Virtual Environment

```bash
python -m venv venv
source venv/bin/activate   # or venv\Scripts\activate on Windows
```


### ▶️ Run Model Script

```bash
python snowpark_modelling.py
```

This will:

* Connect to Snowflake
* Fetch `ML.TRAINING_VIEW`
* Train `Logistic Regression` and `Random Forest` models
* Pickle the best model
* Upload it to `@ML.MODEL_STAGE`
* Register a scoring UDF `ML.SCORE_REPURCHASE(...)`

---

##  Model Insights

* **Models Used**: Logistic Regression, Random Forest
* **Target**: `REPEAT_30D` (binary: 1 = repeat purchase)
* **Features**: Recency, frequency, spend, item counts, discount patterns, segments
* **Train/Test Split**: Stratified 80/20
* **AUC**: ~68–70%

---

##  Model Deployment

* **Stage Used**: `@ML.MODEL_STAGE`
* **Pickled Object**: Includes model, scaler, and feature names
* **UDF Created**: `SCORE_REPURCHASE(...)` takes raw features and returns probability

---

##  Challenges Faced

| Issue                                        | Workaround                             |
| -------------------------------------------- | -------------------------------------- |
| `ModuleNotFoundError: sklearn` in worksheet  | Moved modeling to local environment    |
| Cannot use `session.file.put()` in Snowsight | Used local Snowpark session            |
| `Python 3.8 deprecated` error in UDF         | Switched to `RUNTIME_VERSION = '3.11'` |
| File transfer issues                         | Simplified stage & UDF deployment      |

---

##  Suggestions for Improvement

* Add feature importance logging
* Perform `GridSearchCV` for hyperparameter tuning
* Use LightGBM / XGBoost for better lift
* Add custom segment rules
* Extend stream-task logic to update labels too

---

## References

* [Snowflake Snowpark for Python Docs](https://docs.snowflake.com/en/developer-guide/snowpark/python/index.html)
* [CREATE FUNCTION (Python UDF)](https://docs.snowflake.com/en/sql-reference/sql/create-function-python)
* [Snowsight Worksheets](https://app.snowflake.com/)

---

##  Final Note

This was my **first experience with the Snowflake + Snowpark stack**, and while initially challenging due to unfamiliar syntax and Snowsight limitations (e.g., package support, deprecated Python versions), it became a great learning opportunity in enterprise ML deployment.

I executed all SQL workflows in Snowsight, then shifted to a **local Python environment** for modeling using Snowpark APIs due to compatibility issues. This hybrid approach allowed flexible development while still leveraging Snowflake’s compute and deployment capabilities.

Going forward, I’m excited to explore feature pipelines, task automation, and model monitoring.

