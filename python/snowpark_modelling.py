from snowflake.snowpark import Session
from sklearn.model_selection import train_test_split
from sklearn.linear_model import LogisticRegression
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import roc_auc_score, classification_report
from sklearn.preprocessing import StandardScaler
import pandas as pd
import numpy as np
import os
import pickle


# 1. Connecting to Snowflake (LOCAL connection)
connection_parameters = {
    "account": "dgjzmvv-mc98131",
    "user": "radithya05",
    "password": "R@dithy@151314",
    "role": "ACCOUNTADMIN",
    "warehouse": "FE_WAREHOUSE",
    "database": "FE_DEMO_DB",
    "schema": "ML"
}

session = Session.builder.configs(connection_parameters).create()
print("✅ Connected to Snowflake!")


# 2. Loading the data from Snowflake
session.sql("USE WAREHOUSE FE_WAREHOUSE").collect()
session.sql("USE DATABASE FE_DEMO_DB").collect()
session.sql("USE SCHEMA ML").collect()

df = session.table("TRAINING_VIEW").sample(0.05).to_pandas()
print(f"Loaded {len(df)} rows from Snowflake.")


# 3. Data cleaning and feature prep
df = df.dropna(subset=["REPEAT_30D"]).fillna(0)

label_col = "REPEAT_30D"
id_cols = ["CUST_ID", "SNAP_DT"]
feature_cols = [c for c in df.columns if c not in id_cols + [label_col]]

# Class balancing to fix imbalance (upsample minority class) 
from sklearn.utils import resample

df_majority = df[df[label_col] == 0]
df_minority = df[df[label_col] == 1]

df_minority_upsampled = resample(
    df_minority,
    replace=True, 
    n_samples=len(df_majority), 
    random_state=42
)

df_balanced = pd.concat([df_majority, df_minority_upsampled])
print(f"Balanced dataset size: {len(df_balanced)} rows")

# Proceeding with feature extraction on balanced data
X = df_balanced[feature_cols]
y = df_balanced[label_col].astype(int)


# scaling numeric columns
num_cols = X.select_dtypes(include=[np.number]).columns
scaler = StandardScaler()
X[num_cols] = scaler.fit_transform(X[num_cols])

X_train, X_test, y_train, y_test = train_test_split(
    X, y, stratify=y, test_size=0.2, random_state=42
)


# 4. Train multiple models and evaluate
models = {
    "LogisticRegression": LogisticRegression(max_iter=500),
    "RandomForest": RandomForestClassifier(n_estimators=200, max_depth=8, random_state=42)
}

best_model = None
best_auc = -1

for name, model in models.items():
    model.fit(X_train, y_train)
    probas = model.predict_proba(X_test)[:, 1]
    auc = roc_auc_score(y_test, probas)
    print(f"Model {name} – AUC: {auc:.4f}")
    print(classification_report(y_test, (probas > 0.5).astype(int)))
    if auc > best_auc:
        best_model = (name, model)
        best_auc = auc

model_name, model_obj = best_model
print(f" Best model: {model_name} with AUC {best_auc:.4f}")


# 5. Save and upload model to Snowflake stage
model_dir = "snowflake_model"
os.makedirs(model_dir, exist_ok=True)
model_path = os.path.join(model_dir, "repurchase_model.pkl")

with open(model_path, "wb") as f:
    pickle.dump({"model": model_obj, "scaler": scaler, "features": feature_cols}, f)

session.sql("CREATE STAGE IF NOT EXISTS MODEL_STAGE").collect()
session.file.put(model_path, "@MODEL_STAGE", overwrite=True)
print("✅ Model uploaded to Snowflake stage: MODEL_STAGE")


# 6. Register a placeholder Python UDF for scoring

session.sql("""
CREATE OR REPLACE FUNCTION SCORE_REPURCHASE(
    recency_days FLOAT,
    tenure_days FLOAT,
    orders_30d FLOAT,
    orders_90d FLOAT,
    orders_365d FLOAT,
    items_30d FLOAT,
    items_90d FLOAT,
    items_365d FLOAT,
    spend_30d FLOAT,
    spend_90d FLOAT,
    spend_365d FLOAT,
    avg_discount_365d FLOAT,
    avg_value_per_item_365d FLOAT,
    seg_automobile FLOAT,
    seg_building FLOAT,
    seg_furniture FLOAT,
    seg_household FLOAT,
    seg_machinery FLOAT
)
RETURNS FLOAT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.10'
HANDLER = 'predict'
AS
$$
def predict(*args):
    # Temporary scoring logic
    total = 0.0
    for v in args:
        if v is not None:
            total += float(v)
    return total / 100
$$
""").collect()



print(" UDF SCORE_REPURCHASE created successfully!")
print(" Model training and deployment script finished.")
