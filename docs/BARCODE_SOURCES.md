# 商品条码查询数据源参考（BARCODE_SOURCES）

> 本文件由 `app/docs/API说明/商品条码查询API.md` 上迁而来（v1.14.0）。记录客户端商品扫码链路所用上游（apizero 等）的申请地址、额度与参数口径；服务端代理与接口契约见 [docs/API.md](API.md) 条码段，客户端实现见 `app/lib/services/barcode_service.dart`。
> 仓库不内置任何厂商 Key；数据源开关与候选链以应用设置页及代码为准。

## apizero
申请地址：[https://apizero.cn/marketplace/barcode-lookup](https://apizero.cn/marketplace/barcode-lookup)

## 免费额度
无 Key 调用（按 IP 限制）：每日 20 次 · QPS 1

携带 Key 调用（注册即可获取）：每日 200 次 · QPS 2

## 接入文档
https://apizero.cn/aidocs/barcode-lookup/raw.md

## 接口地址
https://v1.apizero.cn/api/barcode-lookup

## 请求参数
| 参数名	| 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| barcode	| string	| 必填	 | 8~13 位纯数字条形码。支持 EAN-13、UPC-A、EAN-8、UPC-E 等主流标准。示例：6921168509256 |
| mode	| string	| 可选	 | 保留参数：mode=image 时返回该商品的图片二进制（不计费、公开访问，主要由响应中的 image 字段链接自动调用）。示例：image |

## 请求头
| 参数名	| 必填	| 说明 |
| --- | --- | --- |
| Authorization	| 可选	 | 可选 API Key 鉴权。未登录每天有 20 次免费体验额度；登录用户每天 200 次免费 |

## 返回参数（响应字段）
| 字段名	| 类型	| 说明 |
| --- | --- | --- |
| code	| `integer`	| 业务状态码，0 表示成功。示例：0 |
| msg	| `string`	| 人类可读的状态消息。示例：成功 |
| data.barcode	| `string`	| 回显的输入条形码。示例：6921168509256 |
| data.found	| `boolean`	| 是否查到该商品；false 时其余字段均为 null。示例：true |
| data.name	| `string/null`	| 商品名称。示例：农夫山泉 饮用天然水550ml |
| data.brand	| `string/null`	| 品牌。示例：农夫山泉 |
| data.manufacturer	| `string/null`	| 生产厂商 / 经销商。示例：农夫山泉股份有限公司 |
| data.spec	| `string/null`	| 规格（容量 / 重量 / 包装等）。示例：550ml |
| data.price	| `number/null`	| 参考价（人民币元，浮点；仅作参考，非实时市场价）。示例：1.5 |
| data.category	| `string/null`	| 商品分类（部分商品可能为 null）。示例：null |
| data.description	| `string/null`	| 附加描述（部分商品可能为 null）。示例：null |
| data.image	| `string/null`	| 商品图片 URL（自有 CDN 代理）；found=false 时为 null。示例：https://v1.apizero.cn/api/barcode-lookup?mode=image&barcode=6921168509256 |
| request_id	| `string`	| 本次请求 ID（出问题时反馈给客服可快速定位）。示例：mqx8x12345abc |

## 返回示例
```json
{
    "code": 0,
    "msg": "成功",
    "data": {
        "barcode": "6921168509256",
        "found": true,
        "name": "农夫山泉 饮用天然水550ml",
        "brand": "农夫山泉",
        "manufacturer": "农夫山泉股份有限公司",
        "spec": "550ml",
        "price": 1.5,
        "category": null,
        "description": null,
        "image": "https://v1.apizero.cn/api/barcode-lookup?mode=image&barcode=6921168509256"
    },
    "request_id": "mqx8x12345abc"
}
```

# apizero-pro
申请地址：[https://apizero.cn/marketplace/barcode-gs1](https://apizero.cn/marketplace/barcode-gs1)

## 免费额度
无 Key 调用（按 IP 限制）：每日 20 次 · QPS 1

携带 Key 调用（注册即可获取）：每日 20 次 · QPS 2

## 接入文档
https://apizero.cn/aidocs/barcode-gs1/raw.md

## 接口地址
https://v1.apizero.cn/api/barcode-gs1

## 请求参数
| 参数名	| 类型 | 必填	| 说明 |
| --- | --- | --- | --- |
| code	| string	| 必填	| 商品条形码(8/12/13/14 位纯数字，或 16 位 AI(01) 前缀 + GTIN-14)。示例：6921168509256 |

## 请求头
| 参数名	| 必填	| 说明 |
| --- | --- | --- |
| Authorization	| 可选	 | 登录用户传 API Key 享用更高额度；匿名调用每天 20 次免费 |

## 返回参数（响应字段）
| 字段名	| 类型	| 说明 |
| --- | --- | --- |
| barcode	| string	| 13 位标准 EAN-13 条码 |
| gtin14	| string	| 14 位 GTIN（左侧补 0 标准化） |
| found	| boolean	| 是否在 GS1 中国数据库找到；false 时其余业务字段为 null |
| registered	| boolean	| 条码是否已在中国物品编码中心正式注册 |
| registration_message	| string	| 注册状态说明文本 |
| name	| string	| 完整产品名（含品牌+规格） |
| brand	| string	| 品牌名称 |
| general_name	| string	| 产品通用名（如"奶酪（易腐坏）"） |
| feature	| string	| 产品特征描述 |
| category	| string	| 产品分类（含 GPC 分类编号，如"奶酪（易腐坏）(10000028)"） |
| specification	| string	| 规格（如 90克 / 550ml） | 
| net_content	| string	| 净含量 |
| sale_date	| string	| 上市日期（YYYY-MM-DD） |
| manufacturer	| string	| 发布企业名称（官方注册主体） |
| images	| string[]	| 官方商品图 URL 数组（gds.org.cn 域名） |
| qr_active_date	| string	| 二维码激活日期（YYYY年MM月DD日） |
| product_create_date	| string	| 产品信息创建日期（YYYY年MM月DD日） |
| company_register_date	| string	| 企业在编码中心的注册日期（YYYY年MM月DD日） |
| use_days	| integer	| 条码从登记到现在已用天数 |
| country	| string	| 生产国 / 产地（部分备源提供，主源可能为 null） |
| address	| string	| 企业地址（部分备源提供，主源可能为 null） |
| price	| string	| 参考售价（部分备源提供，主源可能为 null） |
| category_code	| string	| GPC 全球品类编码 / 厂商识别代码（部分源提供） |

## 返回示例
```json
{
    "code": 0,
    "msg": "成功",
    "data": {
        "barcode": "6907992700199",
        "gtin14": "06907992700199",
        "found": true,
        "registered": true,
        "registration_message": "该商品条码已经在中国物品编码中心注册，编码信息已按规定通报。",
        "name": "伊利儿童奶酪棒香草冰淇淋味再制干酪",
        "brand": "伊利",
        "general_name": "奶酪（易腐坏）",
        "feature": "伊利儿童奶酪棒香草冰淇淋味再制干酪",
        "category": "奶酪（易腐坏）(10000028)",
        "specification": "90克",
        "net_content": "90克",
        "sale_date": null,
        "manufacturer": "内蒙古伊利实业集团股份有限公司",
        "images": [
            "https:\/\/www.gds.org.cn\/userfile\/uploada\/gra\/sj201210093039959369\/06907992700199\/06907992700199.1.jpg"
        ],
        "qr_active_date": null,
        "product_create_date": "2019年11月18日",
        "company_register_date": null,
        "use_days": 2366,
        "country": null,
        "address": null,
        "price": null,
        "category_code": null
    },
    "request_id": "mp0vcq0fab827132"
}
```

# apibyte
申请地址：[https://apibyte.cn/marketplace/barcode](https://apibyte.cn/marketplace/barcode)

## 免费额度
无 Key 调用（按 IP 限制）：每日 0 次 · QPS 0

携带 Key 调用（注册即可获取）：每日 100 次 · QPS 5

## 接口地址
https://apione.apibyte.cn/api/barcode

## 请求参数
| 参数名	| 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| key	| string	| 必填	 | API Key，也可通过 Header Authorization: Bearer {key} 传入 |
| barcode	| string	| 必填	 | 商品条形码，8~13位数字 |

## 响应参数
| 参数名	| 类型 | 说明
| --- | --- | --- |
| barcode	| string	| 查询的条形码 |
| found	| boolean	| 是否查询到商品 |
| goods_name	| string	| 商品名称 |
| brand	| string	| 品牌/商标 |
| company	| string	| 生产厂商 |
| specification	| string	| 规格 |
| category	| string	| 商品分类 |
| description	| string	| 商品描述 |
| image	| string	| 商品图片URL |
| price	| string	| 参考价格 |

## 响应示例
```json
{
  "msg": "success",
  "code": 200,
  "data": {
    "brand": "可口可乐",
    "found": true,
    "image": "https://example.com/product.jpg",
    "price": "12.90",
    "barcode": "6920354825124",
    "company": "中粮可口可乐饮料有限公司",
    "category": "饮料",
    "goods_name": "可口可乐 碳酸饮料 330ml*6",
    "description": "",
    "specification": "330ml*6"
  },
  "time": 1770590000
}
```

# rollapi
申请地址：[https://www.mxnzp.com?ic=WTBYLO](https://www.mxnzp.com?ic=WTBYLO)

## 免费额度
无 Key 调用（按 IP 限制）：每日 0 次 · QPS 0

携带 Key 调用（注册即可获取）：每日 1000 次 · QPS 1

## 接口地址
https://www.mxnzp.com/api/barcode/goods/details

接口请求示例： https://www.mxnzp.com/api/barcode/goods/details?barcode=6902538005141&app_id=不再提供请自主申请&app_secret=不再提供请自主申请

## 请求参数
| 参数名	| 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| barcode	| string	| 必填	 | 商品条形码，8~13位数字 |
| app_id	| string	| 必填	 | 应用 ID，用于验证请求来源 |
| app_secret	| string	| 必填	 | 应用密钥，用于验证请求来源 |

## 响应参数
| 参数名	| 类型 | 说明
| --- | --- | --- |
| goodsName	| string	| 商品名称 |
| barcode	| string	| 查询的条形码 |
| price	| string	| 参考价格 |
| brand	| string	| 品牌 |
| supplier	| string	| 厂商 |
| standard	| string	| 规格 |


## 响应示例
```json
{
    "code": 1,
    "msg": "数据返回成功",
    "data": {
        "goodsName": "脉动维生素饮料（水蜜桃口味）600ml",
        "barcode": "6902538005141",
        "price": "3.80",
        "brand": "达能",
        "supplier": "达能(中国)食品饮料有限公司",
        "standard": "600ml"
    }
}
```

# Open Food Facts 四库（国际源，免 Key）

**角色**：本机的「国际源」——四个开源数据库联合查询，主源与备源均未命中后启用。**v1.11.4 起受「国际源」总开关（父级）控制**：总开关关闭时本库段整体不发请求（子开关 OFF 四库即使开着也失效）。**免 Key、无需申请**，仅返回英文原名，商品名中文需用户在 App 内自填。

> 商品数据来源：Open Food Facts 等（ODbL 授权）。

## 四域名与 token 映射

| token | 域名 | 覆盖品类 |
| --- | --- | --- |
| `food` | `https://world.openfoodfacts.org` | 食品（默认入口） |
| `beauty` | `https://world.openbeautyfacts.org` | 美妆个护 |
| `product` | `https://world.openproductsfacts.org` | 日用百货（非食品通用） |
| `petfood` | `https://world.openpetfoodfacts.org` | 宠物食品 |

**token 是实测值、勿臆造**：`4006381333931`（盐酥薯条）在 BEAUTY / PRODUCTS / PETFOOD 三库均返回 `different product type: food`；`8425181724361`（TB-039-G / Arregui）在三库返回 `different product type: product`；`3600550578041` 返回 `...: beauty`；`7613034146656`（One mini adult 猫粮）返回 `...: petfood`。

## 接口地址

```
GET https://{域名}/api/v2/product/{barcode}.json?fields=product_name,brands,quantity,categories,image_front_url,image_url
```

## 请求头

| 参数名 | 必填 | 说明 |
| --- | --- | --- |
| User-Agent | **必填** | 必须带自定义 UA（如 `TidyApp/1.11.3 (self-hosted; contact: local)`），否则返回 403 |

## 限流

每库 **15 次 / 分钟**。任一级 429 / 超时 / 非 200 均按异常吞掉并继续下一级，不抛错。

## 返回参数（响应字段与 App 映射）

| 字段名 | 说明 | App 映射 |
| --- | --- | --- |
| `status` | `1` 表示命中 | 命中判定 |
| `status_verbose` | 404 时的状态文本；含 `different product type: <type>` 即跨库路由提示 | 路由下一库 |
| `product_name` | 英文原名 | `name`（商品名） |
| `brands` | 品牌 | `brand` |
| `quantity` | 规格 / 净含量 | `spec` |
| `categories` | 英文分类路径 | `category` |
| `image_front_url` | 正面图 URL | `imageUrl`（优先） |
| `image_url` | 通用图 URL | `imageUrl`（回退） |

## 跨库路由（`status_verbose`）

查询 `food` 库返回 404 时，读响应 body 的 `status_verbose`；若匹配 `different product type: <type>`，把 `<type>` 对应目标库**插到队首**重查，队列 + `visited` 防循环。四个 token 全覆盖，普通 404（无该提示）继续下一库，四库全 miss 静默返回 `found=false`。

## 返回示例（404 跨库路由）
```json
{
    "status": 0,
    "status_verbose": "Product not found.\nThe barcode is not in our database, so it cannot be loaded.\ndifferent product type: product\nIt seems this product has a different product type: product\nYou can try: https://world.openproductsfacts.org"
}
```

## 返回示例（200 命中）
```json
{
    "code": "4006381333931",
    "product_name": "Pommes Würzsalz",
    "brands": "BONIS",
    "quantity": "1000 g",
    "categories": "Foods, Snacks",
    "image_front_url": "https://images.openfoodfacts.org/images/products/400/638/133/3931/front_en.1.400.jpg",
    "image_url": "https://images.openfoodfacts.org/images/products/400/638/133/3931/front_en.1.400.jpg",
    "status": 1
}
```

# UPCitemdb（可选兜底，默认关）

**角色**：本机三级链的**最后一道兜底**——四库均未命中时补查。需科学上网（国内不可达），**trial endpoint 约 100 次 / 天**，商业条款下**默认关闭**，仅在 App「商品扫码设置 → UPCitemdb 兜底（可选）」手动开启。

> **父子层级（v1.11.4，撤销 v1.11.3 v9 的独立语义）**：UPCitemdb 与 OFF 四库同属「国际源」总开关的**子级**——总开关关闭时两者都不再发任何请求；总开关开启时两者各自仍可独立开 / 关。**v1.11.3 v9「国际源关、UPC 开时直接补查 UPC」的语义自此作废。**

## 接口地址

```
GET https://api.upcitemdb.com/prod/trial/lookup?upc={barcode}
```

## 限流

trial endpoint **约 100 次 / 天**；429 / 超时 / 非 200 静默跳过，不抛错。

## 返回参数（响应字段与 App 映射）

响应外层有 `items` 包裹层，取 `items[0]`：

| 字段名 | 说明 | App 映射 |
| --- | --- | --- |
| `items` | 匹配列表（可能为空） | 取 `items[0]` |
| `items[0].title` | 英文原名 | `name`（商品名） |
| `items[0].brand` | 品牌 | `brand` |
| `items[0].category` | 分类 | `category` |
| `items[0].images` | 图片 URL 数组 | `imageUrl`（首元素） |

## 返回示例
```json
{
    "count": 1,
    "success": true,
    "code": "OK",
    "total": 1,
    "items": [
        {
            "upc": "885909918188",
            "title": "MacBook Pro 16\" M1 Max",
            "brand": "Apple",
            "category": "Computers",
            "images": ["https://upcitemdb.com/images/0/885909918188.jpg"]
        }
    ]
}
```

# 备用源（App 端行为说明）

App 扫码查询按「**主源 → 国内备源 → 国际源总开关 →（OFF 四库 / 可选 UPCitemdb）**」顺序自动降级，命中即停、**不合并**多源结果：

1. **主源**：App 内选择（`apizero` / `apizero-pro` / `apibyte` / `rollapi`），即上列四个国内源之一。
2. **国内备源**：另选一个国内源（默认 `apizero-pro`，复用该源已配 Key）；设为「不启用」或等于主源时跳过。
3. **国际源总开关（v1.11.4）**：关闭时 OFF 四库与 UPCitemdb **均不发请求**（子开关即使开着也失效）；开启时进入下两级。
4. **OFF 四库**：总开关开且 OFF 四库子开关开时轮询四库（见上）。
5. **UPCitemdb**：总开关开且 UPC 子开关开时补查（见上）。

**来源标识**：`BarcodeResult.source` 记录命中来源，扫码结果透传到商品表单显示为角标（`本机·apizero` / `本机·OFF` / `本机·美妆` / `本机·日用品` / `本机·宠物` / `本机·UPCitemdb`）；书籍 / 手工录入不显示角标。

**扫码缓存**：按「源组合」隔离（主源 / 备源 / **国际源总开关** / 国际源开关 / UPC 开关任一变化即不读旧缓存）；命中 30 天、未命中 7 天 TTL、500 条 LRU、`queriedAt` UTC 存储。

**全链路诊断（v1.11.4）**：设置页「全链路诊断」走 `BarcodeService.diagnoseBarcode()`——依次独立跑满五步（主源 / 备用源 / OFF 四库逐库 / UPCitemdb），**不受命中即停限制**；任一级异常只记本行失败；只自检、不写缓存、不改扫码角标。