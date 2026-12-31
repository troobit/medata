# Food lookup — Requirements

## Introduction

The food lookup gives the carbohydrate of a food from its description: what it is and, where known, how much and where it was bought. Voice uses it for a spoken food, and it is made so that a photo estimate can use it where the photo gives no size. Its figures feed the dose arithmetic, so each comes from a named source and a wrong match gives a wrong suggested dose.

## Non-Goals

- Changing how a photo is estimated; that is a change to [estimation](../estimation/) when it is wanted.
- Recognising a food from a picture.
- Reading barcodes or labels.
- A figure with no named source. A remote model may give a published figure it read on a page the search found, or, last of all, its own estimate named as one (2.2); it does no arithmetic.

## Requirements

### 1. Asking

**User Story:** As a user, I want to describe a food in my own words, so that I need not search a list.

**Acceptance Criteria:**

1. <a name="1.1"></a>The lookup SHALL take one or more foods, each with an optional amount, in grams, in household measures or as a count (`two muffins`), and an optional place, and SHALL give one answer for each food.  
2. <a name="1.2"></a>It SHALL give the same answer to the same question whichever part of Medata asks.  
3. <a name="1.3"></a>WHERE the food is a drink and its amount is a volume (`a pint of Guinness`, `200 ml of milk`), the lookup SHALL turn the volume into grams by that drink's own density, and the answer SHALL name the density's source as it names a serving's. A pint SHALL be 568 ml and a half pint 284 ml. A volume of a food that is not a drink SHALL be a missing amount (2.3).  
4. <a name="1.4"></a>A figure from an online source for a drink asked for by volume SHALL NOT be given where it is above 20 g of carbohydrate per 100 ml: it is an error or a concentrate.  

### 2. Answering

**User Story:** As a user, I want the figure and where it came from, so that I can judge whether to rely on it.

**Acceptance Criteria:**

1. <a name="2.1"></a>An answer SHALL hold the food matched, its grams, its carbohydrate, and whether the grams were stated by the user or are a usual serving.  
2. <a name="2.2"></a>Each figure, the serving's grams included, SHALL name its source: a published food table, the maker's or seller's own nutrition figures, the user's quick add, or a remote model's answer with the page it read, which counts only where that page is among the addresses the provider's search returned in the same reply. A remote model's own estimate, which is any answer of its without such a page, SHALL be given only where nothing else has the food, and SHALL be named as that model's estimate. A figure with none of these SHALL NOT be given.  
3. <a name="2.3"></a>WHERE the food has no usual serving in any source and the user stated no amount, the answer SHALL give carbohydrate per 100 g and say that the amount is missing.  
4. <a name="2.4"></a>WHERE several foods match and their carbohydrate for the amount differs by more than 10 g, the answer SHALL hold each of them, best match first, for the user to choose from.  
5. <a name="2.5"></a>Medata SHALL work the carbohydrate out itself from the source's figure: grams times carbohydrate per 100 g, or the number of servings times carbohydrate per serving. It SHALL round only the result, a total of several foods SHALL be the sum of their unrounded figures, and the working SHALL be shown on a tap (`80 g × 47.8 g per 100 g = 38 g`).  
6. <a name="2.6"></a>An answer SHALL also hold the food's protein and fat for the amount, each worked out as 2.5 says, WHERE the source of its carbohydrate gives them. A food with no carbohydrate SHALL be answered as any other, with 0 g.  
7. <a name="2.7"></a>A record made from an answer SHALL keep where its figures came from: the source's name, the entry or page they were read from, and when they were looked up.  
8. <a name="2.8"></a>An answer SHALL also hold the food's alcohol for the amount, worked out as 2.5 says, WHERE the source of its carbohydrate gives it. A record made from it holds the alcohol in standard drinks of 10 g ([records 3.2](../records/requirements.md#3.2)).  
9. <a name="2.9"></a>A value a source gives as a trace SHALL be taken as 0 g, except the carbohydrate of a drink that holds alcohol, which SHALL be taken as absent, so that the drink is not answered from that source. A value a source gives as not measured SHALL be taken as absent for every food, never as 0.  
10. <a name="2.10"></a>Carbohydrate SHALL mean what a label in Ireland or the UK means by it: the carbohydrate the body can use, by weight, without the fibre. WHERE a source says it counts carbohydrate another way, its figure SHALL be converted where the source gives what the conversion needs, and otherwise the answer SHALL name the source's way. WHERE a source does not say, the figure SHALL be taken as given.  

### 3. Sources

**User Story:** As a user, I want the closest reliable source used first, so that a pub's own steak and mash beats an average one.

**Acceptance Criteria:**

1. <a name="3.1"></a>The lookup SHALL use the first of these that has the food: the user's quick adds by name; the named place's own published figures; the food database on the phone; other published figures online.  
2. <a name="3.2"></a>It SHALL work with no network from what is on the phone, and SHALL give that where no online answer comes within the time set (3.5).  
3. <a name="3.3"></a>Online figures SHALL come from every source the design lists, not from one database: published food databases first, then the remote model the user has set up for remote estimation, where they have. A source SHALL be addable without changing how the others answer.  
4. <a name="3.4"></a>After the quick adds and before any online source, the lookup SHALL answer from the user's own earlier record of the same words, and the same place where one was named: the food, figure and source that record kept (2.7), so that a food once chosen under 2.4 is not asked about again. An estimate SHALL NOT be given again this way.  
5. <a name="3.5"></a>The time the lookup waits for an online answer SHALL be a setting on the Food lookup screen of Settings, shown with or without developer mode: 5, 8, 15, 30 or 60 seconds; 8 seconds until set, and kept between launches. A change SHALL apply from the next lookup.  

### 4. What leaves the phone

**User Story:** As a user, I want to decide what is sent, so that looking up a food costs me no privacy I did not offer.

**Acceptance Criteria:**

1. <a name="4.1"></a>Online lookup SHALL be a switch in Settings, off by default. It SHALL send the food, its amount and any place the user named, and nothing else except as 4.2 says.  
2. <a name="4.2"></a>WHERE a second switch, off by default, is on, it SHALL also use the phone's location to find which shop, café or pub the user is at. Location SHALL be read only for a lookup and SHALL NOT be stored.  

### 5. Accuracy

**User Story:** As a user, I want the lookup tested on what I eat, so that I know how far to trust it.

**Acceptance Criteria:**

1. <a name="5.1"></a>For at least 16 of 20 foods the user commonly eats, the carbohydrate found SHALL be within 10 g of the figure on the food's label.  
