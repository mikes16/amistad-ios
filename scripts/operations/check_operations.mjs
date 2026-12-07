#!/usr/bin/env node
// Revisa las operaciones GraphQL de la app y sus respuestas de ejemplo.
//
// Con el schema de la API:
//   node scripts/operations/check_operations.mjs --schema <ruta>/schema.graphql
//     valida cada operación contra el schema y escribe, por operación, dos respuestas de ejemplo en
//     Packages/AmistadKit/Tests/<Funcionalidad>Tests/Responses/:
//       <Operación>.full.json     todo lleno: cada opcional con valor y cada lista con un elemento
//       <Operación>.minimal.json  lo mínimo: cada opcional en null (una lista opcional también) y cada
//                                 lista no nula con un elemento, a su vez mínimo (sus opcionales en null)
//   Con --check no escribe: falla si alguna respuesta no está al día.
//
//   Si la operación pide una unión o interfaz (como `deleteMe: DeleteMeResult!`), cada tipo posible es un
//   caso con sus propias dos respuestas: <Operación>.<Tipo>.full.json y <Operación>.<Tipo>.minimal.json.
//   Para eso la selección de la unión pide `__typename` y un fragmento (`... on Tipo`) por cada tipo
//   posible, y la operación pide una sola unión o interfaz.
//
// Sin schema (como en la compilación automática, porque el schema no vive en este repositorio):
//   node scripts/operations/check_operations.mjs
//     revisa que cada operación tenga sus dos respuestas, que no sobren respuestas, que las llaves de
//     cada respuesta sean exactamente los campos que pide la operación y que ninguna traiga una lista vacía
//     (en la mínima, una lista vacía escondería los opcionales de sus elementos). Con una unión, los casos
//     salen de los fragmentos de la operación, y cada respuesta trae el `__typename` de su caso y solo los
//     campos de su fragmento.
//
// Las pruebas de cada funcionalidad decodifican las dos respuestas con su DTO: un campo mal escrito, o un
// opcional mal declarado en cualquier nivel (también dentro de los elementos de una lista), truena en la
// prueba, no en el teléfono. Ver docs/ARQUITECTURA.md, «Por qué no Apollo».

import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  Kind,
  buildSchema,
  getNamedType,
  isAbstractType,
  isEnumType,
  isListType,
  isNonNullType,
  isObjectType,
  isScalarType,
  parse,
  validate,
} from 'graphql'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..')
const SOURCES = path.join(ROOT, 'Packages', 'AmistadKit', 'Sources')
const TESTS = path.join(ROOT, 'Packages', 'AmistadKit', 'Tests')

// Valores fijos para los escalares: las respuestas no cambian de una corrida a otra.
const SCALARS = {
  Int: () => 1,
  Float: () => 1.5,
  Boolean: () => true,
  Date: () => '2026-12-13',
  DateTime: () => '2026-12-13T11:00:00-06:00',
  JSON: () => ({ key: 'value' }),
}

function main(argv) {
  const args = parseArgs(argv)
  const operations = findOperations()
  if (operations.length === 0) fail('No hay operaciones en Packages/AmistadKit/Sources/*/Data/Operations.')

  const problems = []
  for (const operation of operations) {
    try {
      operation.document = parseOperation(operation)
    } catch (error) {
      problems.push(`${operation.relative}: ${error.message}`)
    }
  }
  problems.push(...duplicateNames(operations))
  if (problems.length) report(problems)

  if (args.schema) {
    const schema = buildSchema(fs.readFileSync(args.schema, 'utf8'))
    for (const operation of operations) {
      const errors = validate(schema, operation.document)
      for (const error of errors) problems.push(`${operation.relative}: ${error.message}`)
    }
    if (problems.length) report(problems)
    for (const operation of operations) {
      try {
        operation.cases = casesFromSchema(schema, operation.document)
      } catch (error) {
        problems.push(`${operation.relative}: ${error.message}`)
      }
    }
    if (problems.length) report(problems)

    for (const operation of operations) {
      for (const [kase, variant] of responseKinds(operation)) {
        const file = responsePath(operation, variant, kase)
        const response = { data: sampleResponse(schema, operation.document, variant, kase) }
        // La misma revisión que corre sin schema, sobre lo recién generado: si el generador vuelve a dejar
        // una lista vacía o un null en la llena, falla aquí y no se escribe nada.
        const shape = []
        compareShape(operation.document.definitions[0].selectionSet, response.data, 'data', variant, kase, path.relative(ROOT, file), shape)
        if (shape.length) report(shape.map((problem) => `generador: ${problem}`))
        const text = JSON.stringify(response, null, 2) + '\n'
        const current = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null
        if (current === text) continue
        if (args.check) {
          problems.push(`${path.relative(ROOT, file)} no está al día: vuelve a correr el script sin --check.`)
        } else {
          fs.mkdirSync(path.dirname(file), { recursive: true })
          fs.writeFileSync(file, text)
          console.log(`escrito ${path.relative(ROOT, file)}`)
        }
      }
    }
  } else {
    for (const operation of operations) {
      try {
        operation.cases = casesFromDocument(operation.document)
      } catch (error) {
        problems.push(`${operation.relative}: ${error.message}`)
      }
    }
    if (problems.length) report(problems)
    for (const operation of operations) {
      for (const [kase, variant] of responseKinds(operation)) {
        problems.push(...checkResponseShape(operation, variant, kase))
      }
    }
  }

  problems.push(...strayResponses(operations))
  if (problems.length) report(problems)

  const mode = args.schema ? 'validadas contra el schema' : 'sin schema: solo la forma de las respuestas'
  console.log(`${operations.length} operaciones en orden (${mode}).`)
}

function parseArgs(argv) {
  const args = { schema: null, check: false }
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (arg === '--schema') {
      args.schema = argv[++i]
      if (!args.schema) fail('--schema necesita la ruta del schema.graphql de la API.')
    } else if (arg === '--check') {
      args.check = true
    } else if (arg === '-h' || arg === '--help') {
      console.log('Uso: check_operations.mjs [--schema <schema.graphql> [--check]]')
      process.exit(0)
    } else {
      fail(`Argumento no reconocido: ${arg}`)
    }
  }
  if (args.check && !args.schema) fail('--check necesita --schema.')
  if (args.schema && !fs.existsSync(args.schema)) fail(`No existe ${args.schema}.`)
  return args
}

/** Cada `Sources/<Funcionalidad>/Data/Operations/<Operación>.graphql`, ordenado por nombre de operación. */
function findOperations() {
  const operations = []
  for (const feature of fs.readdirSync(SOURCES).sort()) {
    const folder = path.join(SOURCES, feature, 'Data', 'Operations')
    if (!fs.existsSync(folder)) continue
    for (const file of fs.readdirSync(folder).filter((name) => name.endsWith('.graphql')).sort()) {
      const full = path.join(folder, file)
      operations.push({
        feature,
        name: file.replace(/\.graphql$/, ''),
        file: full,
        relative: path.relative(ROOT, full),
      })
    }
  }
  return operations.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
}

/** Una sola operación por archivo, con el nombre del archivo y solo ASCII (como pide trusted_documents.py). */
function parseOperation(operation) {
  const text = fs.readFileSync(operation.file, 'utf8').trim()
  if (!/^[\x00-\x7F]*$/.test(text)) throw new Error('tiene caracteres que no son ASCII.')
  const document = parse(text)
  const definitions = document.definitions.filter((definition) => definition.kind === Kind.OPERATION_DEFINITION)
  if (definitions.length !== 1) throw new Error('debe tener exactamente una operación.')
  if (document.definitions.some((definition) => definition.kind === Kind.FRAGMENT_DEFINITION)) {
    throw new Error('usa fragmentos; este script todavía no los sabe recorrer.')
  }
  const [definition] = definitions
  if (definition.operation === 'subscription') throw new Error('las suscripciones no se usan en la app.')
  if (definition.name?.value !== operation.name) {
    throw new Error(`la operación se llama ${definition.name?.value ?? '(sin nombre)'}; debe llamarse ${operation.name}.`)
  }
  return document
}

function duplicateNames(operations) {
  const seen = new Map()
  const problems = []
  for (const operation of operations) {
    if (seen.has(operation.name)) {
      problems.push(`${operation.relative}: ya existe una operación ${operation.name} en ${seen.get(operation.name)}.`)
    }
    seen.set(operation.name, operation.relative)
  }
  return problems
}

/** El caso (`null` sin unión) y la variante de cada respuesta de ejemplo de la operación. */
function responseKinds(operation) {
  return operation.cases.flatMap((kase) => ['full', 'minimal'].map((variant) => [kase, variant]))
}

function responsePath(operation, variant, kase) {
  const name = kase ? `${operation.name}.${kase}.${variant}.json` : `${operation.name}.${variant}.json`
  return path.join(TESTS, `${operation.feature}Tests`, 'Responses', name)
}

// MARK: - Uniones e interfaces

/**
 * Los casos de la operación según el schema: los tipos posibles de la única unión o interfaz que pide, en
 * orden, o `[null]` si no pide ninguna. Falla si la selección de la unión no pide `__typename`, si le falta
 * o le sobra un fragmento, o si la operación pide más de una.
 */
function casesFromSchema(schema, document) {
  const found = []
  const walk = (parentType, selectionSet, where) => {
    for (const selection of selectionSet.selections) {
      if (selection.kind !== Kind.FIELD) {
        throw new Error(`${where}: fragmento fuera de una unión o interfaz; no soportado.`)
      }
      if (selection.name.value === '__typename') continue
      const key = selection.alias?.value ?? selection.name.value
      const inner = getNamedType(parentType.getFields()[selection.name.value].type)
      if (isAbstractType(inner)) {
        const possible = schema.getPossibleTypes(inner).map((type) => type.name).sort()
        const conditions = checkAbstractSelection(selection.selectionSet, `${where}.${key}`)
        const missing = possible.filter((name) => !conditions.includes(name))
        const extra = conditions.filter((name) => !possible.includes(name))
        if (missing.length) throw new Error(`${where}.${key} (${inner.name}) no tiene fragmento para ${missing.join(', ')}.`)
        if (extra.length) throw new Error(`${where}.${key}: ${extra.join(', ')} no es un tipo posible de ${inner.name}.`)
        found.push(`${where}.${key}`)
        for (const fragment of selection.selectionSet.selections) {
          if (fragment.kind === Kind.INLINE_FRAGMENT) {
            walk(schema.getType(fragment.typeCondition.name.value), fragment.selectionSet, `${where}.${key}`)
          } else if (fragment.name.value !== '__typename') {
            walk(inner, { selections: [fragment] }, `${where}.${key}`)
          }
        }
      } else if (isObjectType(inner) && selection.selectionSet) {
        walk(inner, selection.selectionSet, `${where}.${key}`)
      }
    }
  }
  const [definition] = document.definitions
  walk(definition.operation === 'mutation' ? schema.getMutationType() : schema.getQueryType(), definition.selectionSet, 'data')
  if (found.length > 1) {
    throw new Error(`pide más de una unión o interfaz (${found.join(', ')}); el script genera los casos de una sola.`)
  }
  return found.length ? casesFromDocument(document) : [null]
}

/**
 * Los casos de la operación sin schema: los tipos de los fragmentos de la única selección que los tiene, en
 * orden, o `[null]` si no tiene fragmentos.
 */
function casesFromDocument(document) {
  const found = []
  const walk = (selectionSet, where) => {
    if (!selectionSet) return
    if (selectionSet.selections.some((selection) => selection.kind === Kind.INLINE_FRAGMENT)) {
      found.push({ where, conditions: checkAbstractSelection(selectionSet, where) })
    }
    for (const selection of selectionSet.selections) {
      if (selection.kind === Kind.FIELD) walk(selection.selectionSet, `${where}.${selection.alias?.value ?? selection.name.value}`)
      else walk(selection.selectionSet, where)
    }
  }
  walk(document.definitions[0].selectionSet, 'data')
  if (found.length > 1) {
    throw new Error(`pide más de una unión o interfaz (${found.map((item) => item.where).join(', ')}); el script genera los casos de una sola.`)
  }
  return found.length ? found[0].conditions : [null]
}

/** La selección de una unión: `__typename` y un fragmento con tipo por caso, sin repetir. Devuelve los tipos, en orden. */
function checkAbstractSelection(selectionSet, where) {
  const fields = selectionSet.selections.filter((selection) => selection.kind === Kind.FIELD)
  if (!fields.some((field) => field.name.value === '__typename' && !field.alias)) {
    throw new Error(`${where} tiene fragmentos pero no pide __typename: la app no sabría qué caso llegó.`)
  }
  const conditions = []
  for (const selection of selectionSet.selections) {
    if (selection.kind !== Kind.INLINE_FRAGMENT) continue
    const condition = selection.typeCondition?.name.value
    if (!condition) throw new Error(`${where}: fragmento sin tipo; no soportado.`)
    if (conditions.includes(condition)) throw new Error(`${where}: dos fragmentos sobre ${condition}.`)
    conditions.push(condition)
  }
  return conditions.sort()
}

// MARK: - Respuestas de ejemplo

function sampleResponse(schema, document, variant, kase) {
  const [definition] = document.definitions
  const root = definition.operation === 'mutation' ? schema.getMutationType() : schema.getQueryType()
  // El tipo que toma la unión en este caso (casesFromSchema ya revisó que sea uno de sus tipos posibles).
  const caseType = kase ? schema.getType(kase) : null
  return sampleSelection(root, definition.selectionSet, variant, caseType)
}

function sampleSelection(parentType, selectionSet, variant, caseType) {
  const result = {}
  for (const selection of selectionSet.selections) {
    if (selection.kind === Kind.INLINE_FRAGMENT) {
      // Dentro de una unión ya resuelta al tipo del caso: los fragmentos de los demás casos no van.
      if (selection.typeCondition.name.value === parentType.name) {
        Object.assign(result, sampleSelection(parentType, selection.selectionSet, variant, caseType))
      }
      continue
    }
    if (selection.kind !== Kind.FIELD) throw new Error(`selección ${selection.kind} no soportada.`)
    const key = selection.alias?.value ?? selection.name.value
    if (selection.name.value === '__typename') {
      result[key] = parentType.name
      continue
    }
    const field = parentType.getFields()[selection.name.value]
    result[key] = sampleValue(field.type, selection, parentType, variant, caseType)
  }
  return result
}

function sampleValue(type, selection, parentType, variant, caseType) {
  // En la respuesta mínima todo lo opcional va en null (también una lista opcional); en la llena, con valor.
  if (!isNonNullType(type) && variant === 'minimal') return null
  const inner = isNonNullType(type) ? type.ofType : type
  // Una lista no nula lleva un elemento en las dos: en la mínima, ese elemento es mínimo (sus opcionales en
  // null), para que la prueba decodifique también los opcionales de lo que viene en listas.
  if (isListType(inner)) return [sampleValue(inner.ofType, selection, parentType, variant, caseType)]
  if (isObjectType(inner)) return sampleSelection(inner, selection.selectionSet, variant, caseType)
  // La unión toma el tipo del caso que se está generando.
  if (isAbstractType(inner)) return sampleSelection(caseType, selection.selectionSet, variant, caseType)
  if (isEnumType(inner)) return inner.getValues()[0].value
  if (isScalarType(inner)) return sampleScalar(inner, selection.name.value, parentType)
  throw new Error(`tipo ${String(inner)} no soportado.`)
}

function sampleScalar(type, fieldName, parentType) {
  if (SCALARS[type.name]) return SCALARS[type.name]()
  if (type.name === 'ID') return `${parentType.name.toLowerCase()}_1`
  if (type.name === 'String') {
    if (/(url|link)$/i.test(fieldName)) return `https://example.org/${parentType.name.toLowerCase()}/${fieldName}`
    return `${parentType.name}.${fieldName}`
  }
  throw new Error(`escalar ${type.name} sin valor de ejemplo: agrégalo a SCALARS.`)
}

// MARK: - Sin schema: la forma de las respuestas

function checkResponseShape(operation, variant, kase) {
  const file = responsePath(operation, variant, kase)
  const relative = path.relative(ROOT, file)
  if (!fs.existsSync(file)) return [`falta ${relative}: corre el script con --schema.`]
  let response
  try {
    response = JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch (error) {
    return [`${relative}: no es JSON válido (${error.message}).`]
  }
  const [definition] = operation.document.definitions
  const problems = []
  compareShape(definition.selectionSet, response?.data, 'data', variant, kase, relative, problems)
  return problems
}

/**
 * Las llaves de `value` son exactamente las que pide la selección. En la selección de una unión cuentan
 * `__typename`, los campos directos y solo el fragmento del caso del archivo (`kase`).
 */
function compareShape(selectionSet, value, where, variant, kase, relative, problems) {
  if (value === null) {
    if (variant === 'full') problems.push(`${relative}: ${where} es null en la respuesta llena.`)
    return
  }
  if (Array.isArray(value)) {
    // En la mínima, una lista vacía escondería los opcionales de sus elementos: una lista opcional va en
    // null y una no nula lleva un elemento mínimo.
    if (value.length === 0) problems.push(`${relative}: ${where} viene vacía; cada lista lleva un elemento (en la mínima, una lista opcional va en null).`)
    value.forEach((item, index) => compareShape(selectionSet, item, `${where}[${index}]`, variant, kase, relative, problems))
    return
  }
  if (!selectionSet) return
  if (typeof value !== 'object') {
    problems.push(`${relative}: ${where} debería ser un objeto.`)
    return
  }
  if (selectionSet.selections.some((selection) => selection.kind === Kind.INLINE_FRAGMENT) && value.__typename !== kase) {
    problems.push(`${relative}: ${where}.__typename es ${JSON.stringify(value.__typename)}; este archivo es del caso ${kase}.`)
  }
  const expected = new Map()
  for (const selection of selectionSet.selections) {
    if (selection.kind !== Kind.INLINE_FRAGMENT) {
      expected.set(selection.alias?.value ?? selection.name.value, selection)
    } else if (selection.typeCondition.name.value === kase) {
      for (const inner of selection.selectionSet.selections) expected.set(inner.alias?.value ?? inner.name.value, inner)
    }
  }
  const actual = Object.keys(value)
  for (const key of expected.keys()) {
    if (!actual.includes(key)) problems.push(`${relative}: falta ${where}.${key}; la respuesta no está al día con la operación.`)
  }
  for (const key of actual) {
    if (!expected.has(key)) problems.push(`${relative}: sobra ${where}.${key}; la operación ya no lo pide.`)
  }
  for (const [key, selection] of expected) {
    if (key in value) compareShape(selection.selectionSet, value[key], `${where}.${key}`, variant, kase, relative, problems)
  }
}

/** Respuestas de operaciones que ya no existen. */
function strayResponses(operations) {
  const expected = new Set(
    operations.flatMap((operation) => responseKinds(operation).map(([kase, variant]) => responsePath(operation, variant, kase))),
  )
  const problems = []
  for (const folder of fs.readdirSync(TESTS).sort()) {
    const responses = path.join(TESTS, folder, 'Responses')
    if (!fs.existsSync(responses)) continue
    for (const file of fs.readdirSync(responses).filter((name) => name.endsWith('.json')).sort()) {
      const full = path.join(responses, file)
      if (!expected.has(full)) problems.push(`${path.relative(ROOT, full)} no corresponde a ninguna operación: bórrala.`)
    }
  }
  return problems
}

function report(problems) {
  for (const problem of problems) console.error(problem)
  process.exit(1)
}

function fail(message) {
  console.error(message)
  process.exit(2)
}

main(process.argv.slice(2))
