// GENERATED CODE - DO NOT MODIFY BY HAND
// Made by dox_builder. Run `dart run build_runner build`.
// ignore_for_file: type=lint

import 'package:dox_core/dox_core.dart';

/// OpenAPI docs found in the code.
/// Use it in `OpenApiConfig(registry: openApiRegistry)`.
const OpenApiRegistry openApiRegistry = OpenApiRegistry(
  operations: <OpenApiOperation>[
    OpenApiOperation(
      controller: 'PostController',
      method: 'index',
      argumentTypes: <String>['DoxRequest'],
      tags: <String>['Post'],
      responses: <int, ResponseDoc>{
        200: ResponseDoc(description: 'Successful response'),
      },
    ),
    OpenApiOperation(
      controller: 'PostController',
      method: 'titles',
      argumentTypes: <String>['DoxRequest'],
      tags: <String>['Post'],
      responses: <int, ResponseDoc>{
        200: ResponseDoc(
          description: 'Successful response',
          schema: <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{},
          },
        ),
      },
    ),
    OpenApiOperation(
      controller: 'PostController',
      method: 'show',
      argumentTypes: <String>['DoxRequest', 'Post'],
      tags: <String>['Post'],
      params: <Map<String, dynamic>>[
        <String, dynamic>{'type': 'string', 'x-dox-arg': 'Post'},
      ],
      responses: <int, ResponseDoc>{
        200: ResponseDoc(description: 'Successful response'),
      },
    ),
    OpenApiOperation(
      controller: 'PostController',
      method: 'store',
      argumentTypes: <String>['DoxRequest', 'CreatePostDto'],
      tags: <String>['Post'],
      schema: <String, dynamic>{'\$ref': '#/components/schemas/CreatePostDto'},
      responses: <int, ResponseDoc>{
        200: ResponseDoc(description: 'Successful response'),
      },
    ),
    OpenApiOperation(
      controller: 'AccountController',
      method: 'transfer',
      argumentTypes: <String>['DoxRequest', 'TransferDto'],
      summary: 'Moves 1 from an account to another one.',
      tags: <String>['Account'],
      schema: <String, dynamic>{'\$ref': '#/components/schemas/TransferDto'},
      responses: <int, ResponseDoc>{
        200: ResponseDoc(description: 'Successful response'),
      },
    ),
  ],
  routes: <OpenApiRouteBinding>[
    OpenApiRouteBinding('GET', '/posts', 'PostController.index'),
    OpenApiRouteBinding('GET', '/titles', 'PostController.titles'),
    OpenApiRouteBinding('GET', '/posts/{post}', 'PostController.show'),
    OpenApiRouteBinding('POST', '/posts', 'PostController.store'),
    OpenApiRouteBinding('POST', '/transfers', 'AccountController.transfer'),
  ],
  schemas: <String, Map<String, dynamic>>{
    'CreatePostDto': <String, dynamic>{
      'type': 'object',
      'title': 'CreatePostDto',
      'properties': <String, dynamic>{
        'title': <String, dynamic>{'type': 'string', 'minLength': 3},
        'author': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
      },
      'required': <dynamic>['title'],
    },
    'TransferDto': <String, dynamic>{
      'type': 'object',
      'title': 'TransferDto',
      'properties': <String, dynamic>{
        'code': <String, dynamic>{'type': 'string'},
        'from': <String, dynamic>{'type': 'string'},
        'to': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['code', 'from', 'to'],
    },
  },
);
