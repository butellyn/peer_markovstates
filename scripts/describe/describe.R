### This script describes various variables of interest
### in the Girls' Brains dataset to get a sense of what
### is available (specifically, timing of variables)
###
### Ellyn Butler
### October 20, 2026

df <- read.csv('~/Documents/Pitt/projects/adversity_markovstates/data/GIRLS_Brain_DataSet_All_04052022_EligibleOnly.csv')

nrow(df) #131

# Variables of interest: 
# ADIS01_AbuseH_1 (History of abuse) - only one person endorsed
# ALEQ (Adolescent Life Events Questionnaire) Dates: ALEQ_C01_Date, ALEQ_C24_Date, ALEQ_C36_Date
# CDRS (Children's Depression Rating Scale) Dates: CDRS_01_Date, CDRS_24_Date, CDRS_36_Date... parent and child report
# ... CDRS_01_CDRS_Total, CDRS_24_CDRS_Total, CDRS_36_CDRS_Total
# CRSS (Children's Response Styles Scale) Dates: CRSS_C01_Date, CRSS_C24_Date, CRSS_C36_Date
# ... CRSS_C01_Rumination, CRSS_C01_Rumination_Brooding, CRSS_C01_Rumination_Reflection, CRSS_C01_Distraction
# CRPBI (Child's Report of Parent Behavior Inventory)
# ... CRPBI_C01_Acceptance, CRPBI_C01_BehavControl, CRPBI_C01_PsyChotrol
# CTQ (Childhood Trauma Questionnaire) Dates: CTQ_P01_Date, CTQ_P24_Date, CTQ_P36_Date ... parent report only
# ... CTQ_P01_PhyAbuse, CTQ_P01_SexAbuse, CTQ_P01_EmoAbuse, CTQ_P01_PhyNeglect, CTQ_P01_EmoNeglect, CTQ_P01_Denial (available at other timepoints)
# EATQ (Early Adolescent Temperament Questionnaire) Dates: EATQ_P01_Date, EATQ_P24_Date, EATQ_P36_Date
# ... parent and child report... but not for Depressive Mood?
# ... EATQ_P01_Aggression, EATQ_P01_Depressive_Mood, EATQ_P01_Fear, EATQ_P01_Frustration, EATQ_P01_Shyness
# ESM (Emotion Socialization Measure)
# ... parent and child report
# FES (Fear of Evaluation Scale) Dates: FES_C01_Date, FES_C24_Date, FES_C36_Date
# ... parent and child report... conflict subscale
# KSADS (Kiddie Schedule for Affective Disorders and Schizophrenia) Dates: K24_Date
# ... K24_MDD_MSP
# LSAS (Liebowitz Social Anxiety Scale) Dates: LSAS_C01_Date, LSAS_C24_Date
# ... LSAS_C01_Anx_S, LSAS_C24_Anx_S, LSAS_C01_Avoid_S, LSAS_C24_Avoid_S
# LSDQ (Loneliness and Social Dissatisfaction Questionnaire) Dates: LSDQ_C01_Date
# ... 
# Menstrual_Cycle_C01_1stMenstrualPeriod, C24, C36
# !!! MFQ (Mood and Feelings Questionnaire) Dates: MFQ_C01_date, MFQ_C06_date, MFQ_C12_date, MFQ_C18_date, MFQ_C24_date, MFQ_C30_date, MFQ_C36_date
# ... MFQ_C01_Total, MFQ_C06_Total, MFQ_C12_Total, MFQ_C18_Total, MFQ_C24_Total, MFQ_C30_Total, MFQ_C36_Total (measures depression severity)
# MSSS (Modified Social Support Survey?)
# NRRQ (Network of Relationships - Relationship Quality)
# ... NRRQ_T_P_C24_CON (conflict with parent?)
# PDS (Puberty Development Scale)
# PID (Personality Inventory for DSM-5) Dates: PID_5_C01_Date, PID_5_C24_Date, PID_5_C36_Date
# ... PID_5_C01_NegAff_Sum
# !!! PRQ (Peer Relations Questionnaire) Dates: PRQ_C01_Date, PRQ_C24_Date, PRQ_C36_Date
# ... PRQ_C24_Victim
# PSWQ (Penn State Worry Questionnaire)
# RSQ (Responses to Stress Questionnaire)
# SCARED (Screen for Child Anxiety Related Disorders) Dates: SCARED_C01_date, SCARED_C06_date, SCARED_C12_date, SCARED_C18_date, SCARED_C24_date, SCARED_C30_date, SCARED_C36_date
# SPSR (Sensitivity to Punishment, Sensitivity to Reward)
# ... potentially a good confounder
# SPAI (Social Phobia and Anxiety Inventory)

# Check dates
df2 <- df[, c(names(df)[grepl('MFQ_.*_date', names(df))], names(df)[grepl('PRQ_.*_Date', names(df))])]
head(df2[, c('MFQ_C18_date', 'PRQ_C24_Date', 'MFQ_C24_date', 'MFQ_C30_date', 'MFQ_C36_date')])


# H1: PRQ_C24_Victim -> Brain at 24 -> MFQ at 30 and 36 (Control for MFQ at closest to just before PRQ_C24)
# H2: Does mentruation status at 24mo moderate any of the links above such that having menstruated makes association stronger?
# E1: How about other pubertal markers?


# Questions
# 1) Time frame of the PRQ? Would love the questionnaire itself